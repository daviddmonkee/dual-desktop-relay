@echo off
setlocal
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

# 解析命令行参数
$tokens = New-Object System.Collections.Generic.List[string]
foreach ($match in [regex]::Matches($rawArgs, '"([^"]*)"|(\S+)')) {
    if ($match.Groups[1].Success) {
        $tokens.Add($match.Groups[1].Value)
    } else {
        $tokens.Add($match.Groups[2].Value)
    }
}

$watchFile = $null
$pollMs = 800
$maxPolls = 0
for ($i = 0; $i -lt $tokens.Count; $i++) {
    if ($tokens[$i] -eq "--watch-file" -and ($i + 1) -lt $tokens.Count) {
        $watchFile = $tokens[$i + 1]
        $i++
    } elseif ($tokens[$i] -eq "--poll-ms" -and ($i + 1) -lt $tokens.Count) {
        $pollMs = [int]$tokens[$i + 1]
        $i++
    } elseif ($tokens[$i] -eq "--max-polls" -and ($i + 1) -lt $tokens.Count) {
        $maxPolls = [int]$tokens[$i + 1]
        $i++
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

    # 剥离外层 Markdown 代码围栏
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
    $checkLines = $normalized -split "`n"

    # 校验首行必须为回执标题
    if ($checkLines[0] -notmatch '^\s*#\s*(环境与任务回执|HANDOFF)') {
        return $null
    }

    # 校验至少包含 2 个标准结构字段，避免误触发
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

$handoffPath = Join-Path $baseDir "HANDOFF.md"
$backupPath = Join-Path $baseDir ".handoff.bak"

# 记录启动时基线哈希，避免把启动前剪贴板里已有内容误写回
$initialText = Read-SourceText
if ($null -eq $initialText) { $initialText = "" }
$lastHash = Get-TextHash -Text $initialText

Write-Host "==========================================" -ForegroundColor Cyan
Write-Host "  Dual Desktop Relay 剪贴板监听已启动" -ForegroundColor Cyan
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host "工作目录: $baseDir"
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

    if (Test-Path -LiteralPath $handoffPath) {
        Copy-Item -LiteralPath $handoffPath -Destination $backupPath -Force
    }
    [IO.File]::WriteAllText($handoffPath, $parsed + "`n", $utf8NoBom)

    $lineCount = ($parsed -split "`n").Count
    $ts = Get-Date -Format "HH:mm:ss"
    Write-Host "[$ts] 已自动写回 HANDOFF.md（共 $lineCount 行），请稍等几秒让 Google Drive 同步。" -ForegroundColor Green
    if ($lineCount -gt 80) {
        Write-Host "[$ts] [提示] 当前回执共 $lineCount 行，超过 80 行建议上限，请把长内容移至 outputs/ 目录。" -ForegroundColor Yellow
    }
}
exit 0
