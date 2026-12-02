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

$watchFile = $null
$pollMs = 800
$maxPolls = 0
$gitCommit = $false
for ($i = 0; $i -lt $tokens.Count; $i++) {
    if ($tokens[$i] -eq "--watch-file") {
        if (($i + 1) -ge $tokens.Count -or $tokens[$i + 1] -match '^--') {
            Write-Host "[错误] --watch-file 参数缺少文件路径。" -ForegroundColor Red
            exit 1
        }
        $watchFile = $tokens[$i + 1]
        $i++
    } elseif ($tokens[$i] -eq "--poll-ms" -and ($i + 1) -lt $tokens.Count) {
        $pollMs = [int]$tokens[$i + 1]
        $i++
    } elseif ($tokens[$i] -eq "--max-polls" -and ($i + 1) -lt $tokens.Count) {
        $maxPolls = [int]$tokens[$i + 1]
        $i++
    } elseif ($tokens[$i] -eq "--git-commit") {
        $gitCommit = $true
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

function Get-TextHash {
    param([string]$Text)
    $val = if ($null -eq $Text) { "" } else { $Text }
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($val)
        $hashBytes = $sha.ComputeHash($bytes)
        return ([BitConverter]::ToString($hashBytes) -replace "-", "")
    } finally {
        $sha.Dispose()
    }
}

function Read-SourceText {
    if ($watchFile) {
        if (-not (Test-Path -LiteralPath $watchFile)) { return "" }
        try {
            return [IO.File]::ReadAllText($watchFile, [Text.Encoding]::UTF8)
        } catch {
            return $null
        }
    } else {
        try {
            $clip = Get-Clipboard -Raw
            if ($null -eq $clip) { return "" }
            return $clip
        } catch {
            return $null
        }
    }
}

function Parse-ValidHandoff {
    param([string]$RawText)
    if ([string]::IsNullOrWhiteSpace($RawText)) { return $null }

    $normalized = ($RawText -replace "`r`n", "`n").Trim()
    $lines = $normalized -split "`n"

    if ($lines.Count -ge 2 -and $lines[0] -match '^\s*```' -and $lines[$lines.Count - 1] -match '^\s*```\s*$') {
        $innerCount = $lines.Count - 2
        if ($innerCount -gt 0) {
            $lines = $lines[1..($lines.Count - 2)]
            $normalized = (($lines -join "`n").Trim())
        } else {
            return $null
        }
    }

    if ([string]::IsNullOrWhiteSpace($normalized)) { return $null }
    if ($normalized -match '================\s*GEMINI\.md\s*================') { return $null }
    $checkLines = $normalized -split "`n"

    if ($checkLines[0] -notmatch '^\s*#\s*(环境与任务回执|HANDOFF)') {
        return $null
    }

    $fieldPatterns = @(
        '最后执行端', '更新时间', '当前总目标', '已完成事项',
        '涉及关键文件', '下一步要做的事', 'Last Agent', 'Updated',
        'Current Goal', 'Next Step'
    )
    $matchedCount = 0
    foreach ($pat in $fieldPatterns) {
        if ($normalized -match [regex]::Escape($pat)) {
            $matchedCount++
        }
    }
    if ($matchedCount -lt 2) {
        return $null
    }

    return $normalized
}

function Invoke-OptionalGitCommit {
    param([string]$RepoDir)
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return }
    Push-Location $RepoDir
    $prevErr = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $inRepo = & git rev-parse --is-inside-work-tree 2>$null
        if ($LASTEXITCODE -ne 0 -or $inRepo -ne "true") { return }
        $statusLine = & git status --porcelain -- HANDOFF.md 2>$null
        if ([string]::IsNullOrWhiteSpace(($statusLine | Out-String))) { return }
        $wasStaged = -not [string]::IsNullOrWhiteSpace(((& git diff --cached --name-only -- HANDOFF.md 2>$null) | Out-String))
        & git add -- HANDOFF.md 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) {
            $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            & git commit --only -m "chore(relay): update handoff snapshot ($ts)" -- HANDOFF.md 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "[$($ts.Substring(11))] [Git] 已仅提交 HANDOFF.md 快照。" -ForegroundColor Green
            } elseif (-not $wasStaged) {
                & git reset -q HEAD -- HANDOFF.md 2>$null | Out-Null
            }
        }
    } finally {
        $ErrorActionPreference = $prevErr
        Pop-Location
    }
}

$handoffPath = Join-Path $baseDir "HANDOFF.md"
$backupPath = Join-Path $baseDir ".handoff.bak"

$initialText = Read-SourceText
if ($null -eq $initialText) { $initialText = "" }
$lastHash = Get-TextHash -Text $initialText

Write-Host "==========================================" -ForegroundColor Cyan
Write-Host "  Dual Desktop Relay 剪贴板监听已启动" -ForegroundColor Cyan
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host "工作目录: $baseDir"
if ($gitCommit) {
    Write-Host "Git 快照: 已开启（每次写回仅提交 HANDOFF.md）" -ForegroundColor DarkCyan
}
Write-Host "使用方式: 在 Gemini 端点击复制 HANDOFF.md 代码块，此处会自动校验并写回本地。"
Write-Host "停止监听: 直接关闭本窗口或按 Ctrl + C。" -ForegroundColor DarkGray
Write-Host ""

$pollCount = 0
while ($maxPolls -le 0 -or $pollCount -lt $maxPolls) {
    Start-Sleep -Milliseconds $pollMs
    $pollCount++

    $currText = Read-SourceText
    if ($null -eq $currText) { continue }

    $currHash = Get-TextHash -Text $currText
    if ($currHash -eq $lastHash) { continue }
    $lastHash = $currHash

    $parsed = Parse-ValidHandoff -RawText $currText
    if ($null -eq $parsed) { continue }

    $currSlot = Get-CurrentSlotName
    if ($parsed -match '(?m)^-\s*\*\*(?:目标槽位|Target Slot)\*\*[：:]\s*([^\r\n]+)$') {
        $declaredSlot = $Matches[1].Trim()
        if (-not [string]::IsNullOrWhiteSpace($declaredSlot) -and $declaredSlot -ne $currSlot) {
            $tsSkip = Get-Date -Format "HH:mm:ss"
            Write-Host "[$tsSkip] [忽略] 剪贴板回执属于槽位 [$declaredSlot]，与当前槽位 [$currSlot] 不符，已拦截防串槽。" -ForegroundColor Yellow
            continue
        }
    }

    $historyDir = Join-Path (Join-Path $baseDir ".handoff-history") $currSlot
    $slotBackupPath = Join-Path $historyDir ".handoff.bak"

    if (Test-Path -LiteralPath $handoffPath) {
        New-Item -ItemType Directory -Force -Path $historyDir | Out-Null
        Copy-Item -LiteralPath $handoffPath -Destination $slotBackupPath -Force
        Copy-Item -LiteralPath $handoffPath -Destination $backupPath -Force
        $stamp = Get-Date -Format "yyyyMMdd-HHmmss-fff"
        $suffix = 1
        $histPath = Join-Path $historyDir ("{0}-{1:D3}-HANDOFF.md" -f $stamp, $suffix)
        while (Test-Path -LiteralPath $histPath) {
            $suffix++
            $histPath = Join-Path $historyDir ("{0}-{1:D3}-HANDOFF.md" -f $stamp, $suffix)
        }
        Copy-Item -LiteralPath $handoffPath -Destination $histPath -Force
        $allHist = Get-ChildItem -LiteralPath $historyDir -Filter "*-HANDOFF.md" -File | Sort-Object Name -Descending
        if ($allHist.Count -gt 10) {
            $allHist | Select-Object -Skip 10 | Remove-Item -Force
        }
    }

    Write-AtomicUtf8File -TargetPath $handoffPath -Content ($parsed + "`n")

    $lineCount = ($parsed -split "`n").Count
    $ts = Get-Date -Format "HH:mm:ss"
    Write-Host "[$ts] 已自动写回 HANDOFF.md（槽位 [$currSlot]，共 $lineCount 行），请稍等几秒让 Google Drive 同步。" -ForegroundColor Green
    if ($lineCount -gt 80) {
        Write-Host "[$ts] [提示] 当前回执共 $lineCount 行，超过 80 行建议上限，请把长内容移至 outputs/ 目录。" -ForegroundColor Yellow
    }
    if ($gitCommit) {
        Invoke-OptionalGitCommit -RepoDir $baseDir
    }
}
exit 0
