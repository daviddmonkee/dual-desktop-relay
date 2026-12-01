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

# 解析命令行参数（支持含空格的 --from "路径"）
$tokens = New-Object System.Collections.Generic.List[string]
foreach ($match in [regex]::Matches($rawArgs, '"([^"]*)"|(\S+)')) {
    if ($match.Groups[1].Success) {
        $tokens.Add($match.Groups[1].Value)
    } else {
        $tokens.Add($match.Groups[2].Value)
    }
}

$fromFile = $null
for ($i = 0; $i -lt $tokens.Count; $i++) {
    if ($tokens[$i] -eq "--from" -and ($i + 1) -lt $tokens.Count) {
        $fromFile = $tokens[$i + 1]
        $i++
    }
}

$rawText = $null
if ($fromFile) {
    if (-not (Test-Path -LiteralPath $fromFile)) {
        Write-Host "[错误] 找不到指定的输入文件: $fromFile" -ForegroundColor Red
        exit 1
    }
    $rawText = [IO.File]::ReadAllText($fromFile, [Text.Encoding]::UTF8)
} else {
    try {
        $rawText = Get-Clipboard -Raw
    } catch {
        Write-Host "[错误] 无法读取系统剪贴板: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}

if ([string]::IsNullOrWhiteSpace($rawText)) {
    Write-Host "[错误] 剪贴板里没有文本，请先在 Gemini 回复末尾复制 HANDOFF.md 代码块。" -ForegroundColor Red
    exit 1
}

$normalized = ($rawText -replace "`r`n", "`n").Trim()
$lines = $normalized -split "`n"

# 自动剥离外层 Markdown 代码围栏
if ($lines.Count -ge 2 -and $lines[0] -match '^\s*```' -and $lines[$lines.Count - 1] -match '^\s*```\s*$') {
    $innerCount = $lines.Count - 2
    if ($innerCount -gt 0) {
        $lines = $lines[1..($lines.Count - 2)]
        $normalized = (($lines -join "`n").Trim())
    } else {
        $normalized = ""
    }
}

if ([string]::IsNullOrWhiteSpace($normalized)) {
    Write-Host "[错误] 剥离代码围栏后内容为空，取消写入。" -ForegroundColor Red
    exit 1
}

# 校验是否为有效回执，防止误覆盖
if ($normalized -notmatch '(?i)(#\s*环境与任务回执|HANDOFF)') {
    Write-Host '[错误] 读取内容不像有效的 HANDOFF 回执（缺少 # 环境与任务回执 或 HANDOFF 标记），已取消写入。' -ForegroundColor Red
    exit 1
}

$handoffPath = Join-Path $baseDir "HANDOFF.md"
$backupPath = Join-Path $baseDir ".handoff.bak"

if (Test-Path -LiteralPath $handoffPath) {
    Copy-Item -LiteralPath $handoffPath -Destination $backupPath -Force
}

[IO.File]::WriteAllText($handoffPath, $normalized + "`n", $utf8NoBom)

$lineCount = ($normalized -split "`n").Count
Write-Host "[成功] 已更新 HANDOFF.md（共 $lineCount 行，UTF-8 无 BOM）。" -ForegroundColor Green
if (Test-Path -LiteralPath $backupPath) {
    Write-Host "       旧版回执已备份至 .handoff.bak" -ForegroundColor DarkGray
}
if ($lineCount -gt 80) {
    Write-Host "[提示] 当前回执共 $lineCount 行，超过了 80 行建议上限，请精简并将长内容移入 outputs/ 目录。" -ForegroundColor Yellow
}
exit 0
