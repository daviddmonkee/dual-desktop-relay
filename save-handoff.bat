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

$tokens = New-Object System.Collections.Generic.List[string]
foreach ($match in [regex]::Matches($rawArgs, '"([^"]*)"|(\S+)')) {
    if ($match.Groups[1].Success) {
        $tokens.Add($match.Groups[1].Value)
    } else {
        $tokens.Add($match.Groups[2].Value)
    }
}

$fromFile = $null
$gitCommit = $false
for ($i = 0; $i -lt $tokens.Count; $i++) {
    if ($tokens[$i] -eq "--from" -and ($i + 1) -lt $tokens.Count) {
        $fromFile = $tokens[$i + 1]
        $i++
    } elseif ($tokens[$i] -eq "--git-commit") {
        $gitCommit = $true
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

if ($normalized -notmatch '(?i)(#\s*环境与任务回执|HANDOFF)') {
    Write-Host '[错误] 读取内容不像有效的 HANDOFF 回执（缺少 # 环境与任务回执 或 HANDOFF 标记），已取消写入。' -ForegroundColor Red
    exit 1
}

$handoffPath = Join-Path $baseDir "HANDOFF.md"
$backupPath = Join-Path $baseDir ".handoff.bak"
$historyDir = Join-Path $baseDir ".handoff-history"

if (Test-Path -LiteralPath $handoffPath) {
    Copy-Item -LiteralPath $handoffPath -Destination $backupPath -Force
    New-Item -ItemType Directory -Force -Path $historyDir | Out-Null
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss-fff"
    $histPath = Join-Path $historyDir "$stamp-HANDOFF.md"
    $suffix = 1
    while (Test-Path -LiteralPath $histPath) {
        $histPath = Join-Path $historyDir "$stamp-$suffix-HANDOFF.md"
        $suffix++
    }
    Copy-Item -LiteralPath $handoffPath -Destination $histPath -Force
    $allHist = Get-ChildItem -LiteralPath $historyDir -Filter "*-HANDOFF.md" -File | Sort-Object Name -Descending
    if ($allHist.Count -gt 10) {
        $allHist | Select-Object -Skip 10 | Remove-Item -Force
    }
}

[IO.File]::WriteAllText($handoffPath, $normalized + "`n", $utf8NoBom)

$lineCount = ($normalized -split "`n").Count
Write-Host "[成功] 已更新 HANDOFF.md（共 $lineCount 行，UTF-8 无 BOM）。" -ForegroundColor Green
if (Test-Path -LiteralPath $backupPath) {
    Write-Host "       旧版回执已备份至 .handoff.bak 与 .handoff-history\" -ForegroundColor DarkGray
}
if ($lineCount -gt 80) {
    Write-Host "[提示] 当前回执共 $lineCount 行，超过了 80 行建议上限，请精简并将长内容移入 outputs/ 目录。" -ForegroundColor Yellow
}

if ($gitCommit) {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Write-Host "[提示] 未检测到 git 命令，已跳过 --git-commit。" -ForegroundColor Yellow
    } else {
        Push-Location $baseDir
        try {
            $inRepo = & git rev-parse --is-inside-work-tree 2>$null
            if ($LASTEXITCODE -ne 0 -or $inRepo -ne "true") {
                Write-Host "[提示] 当前目录不是 Git 仓库，已跳过 --git-commit。" -ForegroundColor Yellow
            } else {
                $statusLine = & git status --porcelain -- HANDOFF.md 2>$null
                if ([string]::IsNullOrWhiteSpace(($statusLine | Out-String))) {
                    Write-Host "[Git] HANDOFF.md 内容无变化，无需提交。" -ForegroundColor DarkGray
                } else {
                    & git add -- HANDOFF.md | Out-Null
                    if ($LASTEXITCODE -eq 0) {
                        $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
                        & git commit --only -m "chore(relay): update handoff snapshot ($ts)" -- HANDOFF.md | Out-Null
                        if ($LASTEXITCODE -eq 0) {
                            Write-Host "[Git] 已仅提交 HANDOFF.md 快照，不影响工作区其他改动。" -ForegroundColor Green
                        } else {
                            Write-Host "[提示] git commit 执行失败，请检查仓库配置（HANDOFF.md 已正常写入）。" -ForegroundColor Yellow
                        }
                    } else {
                        Write-Host "[提示] git add HANDOFF.md 失败（HANDOFF.md 已正常写入）。" -ForegroundColor Yellow
                    }
                }
            }
        } finally {
            Pop-Location
        }
    }
}
exit 0
