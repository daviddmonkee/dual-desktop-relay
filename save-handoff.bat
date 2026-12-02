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

$fromFile = $null
$gitCommit = $false
$ignoreSlot = $false
for ($i = 0; $i -lt $tokens.Count; $i++) {
    if ($tokens[$i] -eq "--from") {
        if (($i + 1) -ge $tokens.Count -or $tokens[$i + 1] -match '^--') {
            Write-Host "[错误] --from 参数缺少输入文件路径。" -ForegroundColor Red
            exit 1
        }
        $fromFile = $tokens[$i + 1]
        $i++
    } elseif ($tokens[$i] -eq "--git-commit") {
        $gitCommit = $true
    } elseif ($tokens[$i] -eq "--ignore-slot") {
        $ignoreSlot = $true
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

$checkLines = $normalized -split "`n"
$hasHeader = ($checkLines[0] -match '^\s*#\s*(环境与任务回执|HANDOFF)')
$isPackedPrompt = ($normalized -match '================\s*GEMINI\.md\s*================')
$hasField = ($normalized -match '(最后执行端|更新时间|当前总目标|已完成事项|涉及关键文件|当前卡点|下一步要做的事|Last Agent|Updated|Current Goal|Next Step)')
if (-not $hasHeader -or $isPackedPrompt -or -not $hasField) {
    Write-Host '[错误] 读取内容不是有效的 HANDOFF 回执（需以 # 环境与任务回执 或 # HANDOFF 开头且包含标准字段），已取消写入。' -ForegroundColor Red
    exit 1
}

$currSlot = Get-CurrentSlotName
if (-not $ignoreSlot -and $normalized -match '(?m)^-\s*\*\*(?:目标槽位|Target Slot)\*\*[：:]\s*([^\r\n]+)$') {
    $declaredSlot = $Matches[1].Trim()
    if (-not [string]::IsNullOrWhiteSpace($declaredSlot) -and $declaredSlot -ne $currSlot) {
        Write-Host "[错误] 回执声明的目标槽位为 [$declaredSlot]，但当前激活槽位为 [$currSlot]，已拦截防止串槽覆盖（强行写入可加 --ignore-slot）。" -ForegroundColor Red
        exit 1
    }
}

$handoffPath = Join-Path $baseDir "HANDOFF.md"
$backupPath = Join-Path $baseDir ".handoff.bak"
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

Write-AtomicUtf8File -TargetPath $handoffPath -Content ($normalized + "`n")

$lineCount = ($normalized -split "`n").Count
Write-Host "[成功] 已更新 HANDOFF.md（槽位 [$currSlot]，共 $lineCount 行，UTF-8 无 BOM）。" -ForegroundColor Green
if (Test-Path -LiteralPath $backupPath) {
    Write-Host "       旧版回执已备份至 .handoff.bak 与 .handoff-history\$currSlot\" -ForegroundColor DarkGray
}
if ($lineCount -gt 80) {
    Write-Host "[提示] 当前回执共 $lineCount 行，超过了 80 行建议上限，请精简并将长内容移入 outputs/ 目录。" -ForegroundColor Yellow
}

if ($gitCommit) {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Write-Host "[提示] 未检测到 git 命令，已跳过 --git-commit。" -ForegroundColor Yellow
    } else {
        Push-Location $baseDir
        $prevErr = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            $inRepo = & git rev-parse --is-inside-work-tree 2>$null
            if ($LASTEXITCODE -ne 0 -or $inRepo -ne "true") {
                Write-Host "[提示] 当前目录不是 Git 仓库，已跳过 --git-commit。" -ForegroundColor Yellow
            } else {
                $statusLine = & git status --porcelain -- HANDOFF.md 2>$null
                if ([string]::IsNullOrWhiteSpace(($statusLine | Out-String))) {
                    Write-Host "[Git] HANDOFF.md 内容无变化，无需提交。" -ForegroundColor DarkGray
                } else {
                    $wasStaged = -not [string]::IsNullOrWhiteSpace(((& git diff --cached --name-only -- HANDOFF.md 2>$null) | Out-String))
                    & git add -- HANDOFF.md 2>$null | Out-Null
                    if ($LASTEXITCODE -eq 0) {
                        $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
                        & git commit --only -m "chore(relay): update handoff snapshot ($ts)" -- HANDOFF.md 2>$null | Out-Null
                        if ($LASTEXITCODE -eq 0) {
                            Write-Host "[Git] 已仅提交 HANDOFF.md 快照，不影响工作区其他改动。" -ForegroundColor Green
                        } else {
                            if (-not $wasStaged) {
                                & git reset -q HEAD -- HANDOFF.md 2>$null | Out-Null
                            }
                            Write-Host "[提示] git commit 执行失败，已回退暂存状态（HANDOFF.md 已正常写入）。" -ForegroundColor Yellow
                        }
                    } else {
                        Write-Host "[提示] git add HANDOFF.md 失败（HANDOFF.md 已正常写入）。" -ForegroundColor Yellow
                    }
                }
            }
        } finally {
            $ErrorActionPreference = $prevErr
            Pop-Location
        }
    }
}
exit 0
