@echo off
setlocal DisableDelayedExpansion
chcp 65001 >nul
set "RELAY_SELF=%~f0"
set "RELAY_DIR=%~dp0"
set "RELAY_ARGS=%*"
set "NO_PAUSE=0"
for %%A in (%*) do if /i "%%~A"=="--no-pause" set "NO_PAUSE=1"

powershell -NoProfile -ExecutionPolicy Bypass -Command "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $s=[IO.File]::ReadAllText($env:RELAY_SELF,[Text.Encoding]::UTF8); $m='###PS_'+'BEGIN###'; $code=$s.Substring($s.IndexOf($m)+$m.Length); & ([ScriptBlock]::Create($code))"
set "EXIT_CODE=%ERRORLEVEL%"

if "%NO_PAUSE%"=="0" pause
exit /b %EXIT_CODE%

###PS_BEGIN###
$ErrorActionPreference = "Stop"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$baseDir = $env:RELAY_DIR
$rawArgs = if ($env:RELAY_ARGS) { $env:RELAY_ARGS } else { "" }

$tokens = New-Object System.Collections.Generic.List[string]
foreach ($match in [regex]::Matches($rawArgs, '"([^"]*)"|(\S+)')) {
    if ($match.Groups[1].Success) {
        $tokens.Add($match.Groups[1].Value)
    } else {
        $tokens.Add($match.Groups[2].Value)
    }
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
        $targetIndex = [int]$tokens[$i + 1]
        $i++
    }
}

$handoffPath = Join-Path $baseDir "HANDOFF.md"
$backupPath = Join-Path $baseDir ".handoff.bak"
$historyDir = Join-Path $baseDir ".handoff-history"

$historyFiles = @()
if (Test-Path -LiteralPath $historyDir) {
    $historyFiles = @(Get-ChildItem -LiteralPath $historyDir -Filter "*-HANDOFF.md" -File | Sort-Object Name -Descending)
}

function Show-HistoryList {
    param($Files)
    Write-Host "历史回执快照列表（1 为最新覆盖前版本）：" -ForegroundColor Cyan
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
    # 先读取源快照内容到内存，避免当 SourceFile 就是 .handoff.bak 时被下方备份动作覆盖
    $raw = ([IO.File]::ReadAllText($SourceFile, [Text.Encoding]::UTF8) -replace "`r`n", "`n").TrimEnd() + "`n"
    if (Test-Path -LiteralPath $handoffPath) {
        Copy-Item -LiteralPath $handoffPath -Destination $backupPath -Force
    }
    [IO.File]::WriteAllText($handoffPath, $raw, $utf8NoBom)
    Write-Host "[成功] 已回滚 HANDOFF.md 至 $Label（回滚前版本已备份到 .handoff.bak）。" -ForegroundColor Green
}

if ($listOnly) {
    if ($historyFiles.Count -eq 0) {
        Write-Host "[提示] .handoff-history 目录暂无历史快照。" -ForegroundColor Yellow
        exit 0
    }
    Show-HistoryList -Files $historyFiles
    exit 0
}

if ($useLatest) {
    if ($historyFiles.Count -gt 0) {
        Restore-Snapshot -SourceFile $historyFiles[0].FullName -Label $historyFiles[0].Name
        exit 0
    } elseif (Test-Path -LiteralPath $backupPath) {
        Restore-Snapshot -SourceFile $backupPath -Label ".handoff.bak"
        exit 0
    } else {
        Write-Host "[错误] 未找到任何历史快照或 .handoff.bak 备份。" -ForegroundColor Red
        exit 1
    }
}

if ($null -ne $targetIndex) {
    if ($targetIndex -lt 1 -or $targetIndex -gt $historyFiles.Count) {
        Write-Host "[错误] 序号 [$targetIndex] 超出范围（当前共有 $($historyFiles.Count) 份历史快照）。" -ForegroundColor Red
        exit 1
    }
    $picked = $historyFiles[$targetIndex - 1]
    Restore-Snapshot -SourceFile $picked.FullName -Label $picked.Name
    exit 0
}

# 默认双击交互模式
if ($historyFiles.Count -eq 0) {
    if (Test-Path -LiteralPath $backupPath) {
        $ans = (Read-Host "暂无 .handoff-history 快照，发现 .handoff.bak，是否回滚？(Y/n)").Trim()
        if ($ans -eq "" -or $ans -match '^(y|yes)$') {
            Restore-Snapshot -SourceFile $backupPath -Label ".handoff.bak"
        }
        exit 0
    }
    Write-Host "[提示] 暂无可回滚的历史快照。" -ForegroundColor Yellow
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
