@echo off
setlocal DisableDelayedExpansion
chcp 65001 >nul
set "RELAY_SELF=%~f0"
set "RELAY_DIR=%~dp0"
set "NO_PAUSE=0"
set "RELAY_ARGC=0"

:parse_args
if "%~1"=="" goto :args_done
set /a RELAY_ARGC+=1
set "RELAY_TMP=%~1"
call set "RELAY_ARG_%RELAY_ARGC%=%%RELAY_TMP%%"
if /i "%~1"=="--no-pause" set "NO_PAUSE=1"
shift
goto :parse_args
:args_done

powershell -NoProfile -ExecutionPolicy Bypass -Command "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $s=[IO.File]::ReadAllText($env:RELAY_SELF,[Text.Encoding]::UTF8); $m='###PS_'+'BEGIN###'; $code=$s.Substring($s.IndexOf($m)+$m.Length); & ([ScriptBlock]::Create($code))"
set "EXIT_CODE=%ERRORLEVEL%"

if "%NO_PAUSE%"=="0" pause
exit /b %EXIT_CODE%

###PS_BEGIN###
$ErrorActionPreference = "Stop"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$baseDir = $env:RELAY_DIR

$tokens = New-Object System.Collections.Generic.List[string]
$argc = if ($env:RELAY_ARGC) { [int]$env:RELAY_ARGC } else { 0 }
for ($idx = 1; $idx -le $argc; $idx++) {
    $val = [Environment]::GetEnvironmentVariable("RELAY_ARG_$idx")
    if ($null -ne $val) { $tokens.Add($val) }
}

$listOnly = $false
$useLatest = $false
$targetIndex = $null
for ($i = 0; $i -lt $tokens.Count; $i++) {
    if ($tokens[$i] -eq "--list") {
        $listOnly = $true
    } elseif ($tokens[$i] -eq "--latest") {
        $useLatest = $true
    } elseif ($tokens[$i] -eq "--index" -and ($i + 1) -lt $tokens.Count) {
        $parsedIdx = 0
        if (-not [int]::TryParse($tokens[$i + 1], [ref]$parsedIdx) -or $parsedIdx -lt 1) {
            Write-Host "[错误] --index 参数必须为正整数。" -ForegroundColor Red
            exit 1
        }
        $targetIndex = $parsedIdx
        $i++
    }
}

function Get-CurrentSlotName {
    $marker = Join-Path $baseDir ".handoff-slots\.current"
    if (Test-Path -LiteralPath $marker) {
        $n = ([IO.File]::ReadAllText($marker, [Text.Encoding]::UTF8)).Trim()
        if (-not [string]::IsNullOrWhiteSpace($n) -and $n -match '^[\w\-\u4e00-\u9fa5]+$') {
            return $n
        }
    }
    return "default"
}

function Write-AtomicUtf8File {
    param([string]$TargetPath, [string]$Content)
    $parent = Split-Path -Parent $TargetPath
    $tmpPath = Join-Path $parent (".handoff.tmp.{0}.{1}" -f $PID, ([guid]::NewGuid().ToString("N").Substring(0, 6)))
    try {
        [IO.File]::WriteAllText($tmpPath, $Content, $utf8NoBom)
        if (Test-Path -LiteralPath $TargetPath) {
            try {
                [IO.File]::Replace($tmpPath, $TargetPath, $null, $true)
                return
            } catch {}
        }
        try {
            Move-Item -LiteralPath $tmpPath -Destination $TargetPath -Force -ErrorAction Stop
        } catch {
            [IO.File]::Copy($tmpPath, $TargetPath, $true)
        }
    } finally {
        if (Test-Path -LiteralPath $tmpPath) {
            Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        }
    }
}

$currSlot = Get-CurrentSlotName
$handoffPath = Join-Path $baseDir "HANDOFF.md"
$backupPath = Join-Path $baseDir ".handoff.bak"
$historyRoot = Join-Path $baseDir ".handoff-history"
$slotHistoryDir = Join-Path $historyRoot $currSlot
$slotBackupPath = Join-Path $slotHistoryDir ".handoff.bak"

$hasOtherSlotHistory = $false
if (Test-Path -LiteralPath $historyRoot) {
    $otherDirs = @(Get-ChildItem -LiteralPath $historyRoot -Directory | Where-Object { $_.Name -ne "default" })
    if ($otherDirs.Count -gt 0) { $hasOtherSlotHistory = $true }
}

$usableFallbackBak = $null
if (Test-Path -LiteralPath $slotBackupPath) {
    $usableFallbackBak = $slotBackupPath
} elseif ($currSlot -eq "default" -and -not $hasOtherSlotHistory -and (Test-Path -LiteralPath $backupPath)) {
    $usableFallbackBak = $backupPath
}

$historyFiles = @()
if (Test-Path -LiteralPath $slotHistoryDir) {
    $historyFiles = @(Get-ChildItem -LiteralPath $slotHistoryDir -Filter "*-HANDOFF.md" -File | Sort-Object Name -Descending)
}
# 仅在 default 槽位下向下兼容读取早期根目录历史快照
if ($historyFiles.Count -eq 0 -and $currSlot -eq "default" -and (Test-Path -LiteralPath $historyRoot)) {
    $historyFiles = @(Get-ChildItem -LiteralPath $historyRoot -Filter "*-HANDOFF.md" -File | Sort-Object Name -Descending)
}

function Show-HistoryList {
    param($Files)
    Write-Host "槽位 [$currSlot] 历史回执快照列表（1 为最新覆盖前版本）：" -ForegroundColor Cyan
    for ($idx = 0; $idx -lt $Files.Count; $idx++) {
        $f = $Files[$idx]
        $lines = [IO.File]::ReadAllLines($f.FullName, [Text.Encoding]::UTF8)
        $summary = ""
        foreach ($l in $lines) {
            if ($l -match '当前总目标\*\*：\s*(.+)$' -or $l -match '最后执行端\*\*：\s*(.+)$') {
                $summary = ($summary + " " + $Matches[1].Trim()).Trim()
            }
        }
        if ([string]::IsNullOrWhiteSpace($summary)) {
            $summary = ($lines | Select-Object -First 2) -join " / "
        }
        Write-Host ("  [{0}] {1} ({2} 行) — {3}" -f ($idx + 1), $f.Name, $lines.Count, $summary)
    }
}

function Restore-Snapshot {
    param([string]$SourceFile, [string]$Label)
    $raw = ([IO.File]::ReadAllText($SourceFile, [Text.Encoding]::UTF8) -replace "`r`n", "`n").TrimEnd() + "`n"
    if (Test-Path -LiteralPath $handoffPath) {
        Copy-Item -LiteralPath $handoffPath -Destination $backupPath -Force
    }
    Write-AtomicUtf8File -TargetPath $handoffPath -Content $raw
    Write-Host "[成功] 已回滚槽位 [$currSlot] 的 HANDOFF.md 至 $Label（回滚前版本已备份到 .handoff.bak）。" -ForegroundColor Green
}

if ($listOnly) {
    if ($historyFiles.Count -eq 0) {
        Write-Host "[提示] 槽位 [$currSlot] 暂无历史快照。" -ForegroundColor Yellow
        exit 0
    }
    Show-HistoryList -Files $historyFiles
    exit 0
}

if ($useLatest) {
    if ($historyFiles.Count -gt 0) {
        Restore-Snapshot -SourceFile $historyFiles[0].FullName -Label $historyFiles[0].Name
        exit 0
    } elseif ($usableFallbackBak) {
        Restore-Snapshot -SourceFile $usableFallbackBak -Label (Split-Path -Leaf $usableFallbackBak)
        exit 0
    } else {
        Write-Host "[错误] 槽位 [$currSlot] 未找到任何历史快照或可用备份。" -ForegroundColor Red
        exit 1
    }
}

if ($null -ne $targetIndex) {
    if ($targetIndex -lt 1 -or $targetIndex -gt $historyFiles.Count) {
        Write-Host "[错误] 序号 [$targetIndex] 超出范围（槽位 [$currSlot] 共有 $($historyFiles.Count) 份历史快照）。" -ForegroundColor Red
        exit 1
    }
    $picked = $historyFiles[$targetIndex - 1]
    Restore-Snapshot -SourceFile $picked.FullName -Label $picked.Name
    exit 0
}

if ($historyFiles.Count -eq 0) {
    if ($usableFallbackBak) {
        $ans = (Read-Host "暂无 .handoff-history 快照，发现可用备份，是否回滚？(Y/n)").Trim()
        if ($ans -eq "" -or $ans -match '^(y|yes)$') {
            Restore-Snapshot -SourceFile $usableFallbackBak -Label (Split-Path -Leaf $usableFallbackBak)
        }
        exit 0
    }
    Write-Host "[提示] 槽位 [$currSlot] 暂无可回滚的历史快照。" -ForegroundColor Yellow
    exit 0
}

Show-HistoryList -Files $historyFiles
Write-Host ""
$inputIdx = (Read-Host "请输入要回滚的序号（直接回车默认回滚到 [1]，输入 q 取消）").Trim()
if ($inputIdx -eq "q" -or $inputIdx -eq "Q") {
    Write-Host "已取消回滚。"
    exit 0
}
if ($inputIdx -eq "") { $inputIdx = "1" }
$num = 0
if (-not [int]::TryParse($inputIdx, [ref]$num) -or $num -lt 1 -or $num -gt $historyFiles.Count) {
    Write-Host "[错误] 无效序号 [$inputIdx]。" -ForegroundColor Red
    exit 1
}
$picked = $historyFiles[$num - 1]
Restore-Snapshot -SourceFile $picked.FullName -Label $picked.Name
exit 0
