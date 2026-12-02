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
$baseDir = $env:RELAY_DIR

$tokens = New-Object System.Collections.Generic.List[string]
$argc = if ($env:RELAY_ARGC) { [int]$env:RELAY_ARGC } else { 0 }
for ($idx = 1; $idx -le $argc; $idx++) {
    $val = [Environment]::GetEnvironmentVariable("RELAY_ARG_$idx")
    if ($null -ne $val) { $tokens.Add($val) }
}

$statusOnly = $false
foreach ($t in $tokens) {
    if ($t -eq "status" -or $t -eq "--status") {
        $statusOnly = $true
    }
}

function Estimate-Tokens {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return 0 }
    $nonAscii = ([regex]::Matches($Text, '[^\x00-\x7F]')).Count
    $ascii = $Text.Length - $nonAscii
    return [int][Math]::Ceiling($nonAscii * 1.2 + $ascii / 4.0)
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

function Read-SafeChars {
    param([string]$Path, [int]$MaxLines = 300)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return "" }
    $lines = New-Object System.Collections.Generic.List[string]
    $reader = New-Object System.IO.StreamReader($Path, [Text.Encoding]::UTF8, $true)
    try {
        while (-not $reader.EndOfStream -and $lines.Count -lt $MaxLines) {
            $lines.Add($reader.ReadLine())
        }
    } finally {
        $reader.Dispose()
    }
    return ($lines -join "`n")
}

function Show-Dashboard {
    $currSlot = Get-CurrentSlotName
    $slotsDir = Join-Path $baseDir ".handoff-slots"
    $slotFiles = if (Test-Path -LiteralPath $slotsDir) { @(Get-ChildItem -LiteralPath $slotsDir -Filter "*.md" -File) } else { @() }
    $slotCount = [Math]::Max(1, $slotFiles.Count)

    $geminiPath = Join-Path $baseDir "GEMINI.md"
    $skillPath = Join-Path $baseDir ".agents\skills\dual-relay\SKILL.md"
    if (-not (Test-Path -LiteralPath $skillPath)) {
        $altSkill = Join-Path $baseDir ".agent\skills\dual-relay\SKILL.md"
        if (Test-Path -LiteralPath $altSkill) { $skillPath = $altSkill }
    }
    $handoffPath = Join-Path $baseDir "HANDOFF.md"

    $geminiTxt = if (Test-Path -LiteralPath $geminiPath) { [IO.File]::ReadAllText($geminiPath, [Text.Encoding]::UTF8) } else { "" }
    $skillTxt = if (Test-Path -LiteralPath $skillPath) { [IO.File]::ReadAllText($skillPath, [Text.Encoding]::UTF8) } else { "" }
    $handoffTxt = if (Test-Path -LiteralPath $handoffPath) { [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8) } else { "" }

    $geminiTok = Estimate-Tokens -Text $geminiTxt
    $skillTok = Estimate-Tokens -Text $skillTxt
    $handoffTok = Estimate-Tokens -Text $handoffTxt
    $handoffLines = if ($handoffTxt) { ($handoffTxt -replace "`r`n", "`n" -split "`n").Count } else { 0 }

    $goalSummary = "（尚未创建 HANDOFF.md）"
    if ($handoffTxt) {
        $goalSummary = "（未填写总目标）"
        foreach ($l in ($handoffTxt -split "`r?`n")) {
            if ($l -match '当前总目标\*\*：\s*(.+)$') {
                $goalSummary = $Matches[1].Trim()
                break
            }
        }
    }

    # 粗略统计引用的产出文件与代码切片体量（仅纯本地只读估算）
    $extraChars = 0
    $extraTok = 0
    $baseFull = ([IO.Path]::GetFullPath($baseDir)).TrimEnd('\') + '\'
    if ($handoffTxt) {
        foreach ($m in [regex]::Matches($handoffTxt, '(?i)outputs[/\\]([^\r\n`*?"<>|]+?\.md)(?=[`\s\)\],，。；;]|$)')) {
            $rel = "outputs\" + ($m.Groups[1].Value.Trim() -replace '/', '\')
            if ($rel -notmatch '\.\.') {
                $fullRef = [IO.Path]::GetFullPath((Join-Path $baseFull $rel))
                if ($fullRef.StartsWith($baseFull, [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $fullRef -PathType Leaf)) {
                    $sample = Read-SafeChars -Path $fullRef -MaxLines 300
                    $extraChars += $sample.Length
                    $extraTok += (Estimate-Tokens -Text $sample)
                }
            }
        }
        foreach ($m in [regex]::Matches($handoffTxt, '`([^`\r\n:]+):(\d+)-(\d+)`')) {
            $relRaw = $m.Groups[1].Value.Trim()
            $sLine = 0; $eLine = 0
            if (-not [int]::TryParse($m.Groups[2].Value, [ref]$sLine) -or -not [int]::TryParse($m.Groups[3].Value, [ref]$eLine)) { continue }
            if ($relRaw -match '://' -or $relRaw -match '^\s*[/\\]' -or $relRaw -match '^[A-Za-z]:' -or $relRaw -match '\.\.') { continue }
            $fullSlice = [IO.Path]::GetFullPath((Join-Path $baseFull ($relRaw -replace '/', '\').TrimStart('\')))
            if ($fullSlice.StartsWith($baseFull, [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $fullSlice -PathType Leaf)) {
                $sample = Read-SafeChars -Path $fullSlice -MaxLines ([Math]::Min(200, [Math]::Max(1, $eLine - $sLine + 1)))
                $extraChars += $sample.Length
                $extraTok += (Estimate-Tokens -Text $sample)
            }
        }
    }

    $packChars = $geminiTxt.Length + $handoffTxt.Length + $extraChars
    $packTok = $geminiTok + $handoffTok + $extraTok
    $budgetRef = 24000
    $pct = [int][Math]::Min(100, [Math]::Round(($packChars * 100.0) / $budgetRef))
    $filled = [int][Math]::Min(10, [Math]::Round(($pct / 10.0)))
    $bar = ("#" * $filled) + ("." * (10 - $filled))

    # 历史快照统计
    $histRoot = Join-Path $baseDir ".handoff-history"
    $slotHistDir = Join-Path $histRoot $currSlot
    $histCount = 0
    if (Test-Path -LiteralPath $slotHistDir) {
        $histCount = @(Get-ChildItem -LiteralPath $slotHistDir -Filter "*-HANDOFF.md" -File).Count
    } elseif ($currSlot -eq "default" -and (Test-Path -LiteralPath $histRoot)) {
        $histCount = @(Get-ChildItem -LiteralPath $histRoot -Filter "*-HANDOFF.md" -File).Count
    }

    # 冷却状态读取
    $quotaFile = Join-Path $baseDir ".relay-quota.json"
    $quotaDesc = "无本地冷却记录"
    $quotaColor = "Green"
    if (Test-Path -LiteralPath $quotaFile) {
        try {
            $qData = ([IO.File]::ReadAllText($quotaFile, [Text.Encoding]::UTF8)) | ConvertFrom-Json
            $resume = [DateTimeOffset]::Parse($qData.resumeAt)
            $left = $resume - [DateTimeOffset]::Now
            if ($left.TotalSeconds -le 0) {
                $quotaDesc = "预计冷却窗口已结束（原定 $($resume.ToString('HH:mm'))）"
                $quotaColor = "Green"
            } else {
                $hrs = [int][Math]::Floor($left.TotalHours)
                $mins = $left.Minutes
                $quotaDesc = "冷却窗口中，剩余约 ${hrs}h ${mins}m（预计 $($resume.ToString('HH:mm')) 恢复）"
                $quotaColor = "Yellow"
            }
        } catch {
            $quotaDesc = "冷却记录格式异常"
            $quotaColor = "Yellow"
        }
    }

    Write-Host "==========================================================" -ForegroundColor Cyan
    Write-Host "  Dual Desktop Relay 控制台与本地上下文水位看板" -ForegroundColor Cyan
    Write-Host "==========================================================" -ForegroundColor Cyan
    Write-Host "工作目录  : $baseDir"
    Write-Host "当前槽位  : [$currSlot]（共 $slotCount 个槽位） | 历史快照: $histCount 份" -ForegroundColor White
    Write-Host "当前目标  : $goalSummary" -ForegroundColor White
    Write-Host "协议底座  : GEMINI.md (~$geminiTok tokens) + SKILL.md (~$skillTok tokens)" -ForegroundColor DarkGray
    Write-Host "当前回执  : HANDOFF.md ($handoffLines / 80 行, ~$handoffTok tokens)" -ForegroundColor White
    Write-Host ("打包水位  : [{0}] {1}% ({2} / {3} 字符, 粗略估算 ~{4} tokens)" -f $bar, $pct, $packChars, $budgetRef, $packTok) -ForegroundColor $(if ($pct -ge 85) { "Yellow" } else { "Cyan" })
    Write-Host "冷却备忘  : $quotaDesc" -ForegroundColor $quotaColor

    if (-not (Test-Path -LiteralPath $geminiPath) -or -not (Test-Path -LiteralPath $handoffPath)) {
        Write-Host "[建议] 尚未初始化底座，按 [7] 即可一键生成规则文件。" -ForegroundColor Yellow
    } elseif ($handoffLines -gt 65) {
        Write-Host "[建议] HANDOFF.md 已超过 65 行，建议把长方案或细节拆入 outputs/ 目录。" -ForegroundColor Yellow
    }
    Write-Host "----------------------------------------------------------" -ForegroundColor DarkGray
}

if ($statusOnly) {
    Show-Dashboard
    exit 0
}

while ($true) {
    Show-Dashboard
    Write-Host "[1] 打包上下文到剪贴板 (pack-prompt)    [2] 从剪贴板保存回执 (save-handoff)"
    Write-Host "[3] 开启剪贴板自动监听 (watch-handoff)  [4] 多任务槽位管理 (slot)"
    Write-Host "[5] 历史快照查看与回滚 (rollback)       [6] 本地 5h 冷却备忘 (quota-timer)"
    Write-Host "[7] 初始化/补齐协议文件 (init)          [0] 退出"
    Write-Host ""
    $choice = (Read-Host "请选择操作编号").Trim()

    $subScript = $null
    $subArgs = "--no-pause"
    switch ($choice) {
        "0" { exit 0 }
        ""  { exit 0 }
        "1" { $subScript = "pack-prompt.bat" }
        "2" { $subScript = "save-handoff.bat" }
        "3" { $subScript = "watch-handoff.bat" }
        "4" { $subScript = "slot.bat"; $subArgs = "" }
        "5" { $subScript = "rollback-handoff.bat"; $subArgs = "" }
        "6" { $subScript = "quota-timer.bat"; $subArgs = "" }
        "7" { $subScript = "init-dual-relay.bat" }
        default {
            Write-Host "[提示] 无效编号 [$choice]，请输入 0-7。" -ForegroundColor Yellow
            continue
        }
    }

    $targetBat = Join-Path $baseDir $subScript
    if (-not (Test-Path -LiteralPath $targetBat)) {
        Write-Host "[错误] 找不到脚本: $subScript" -ForegroundColor Red
        continue
    }
    Push-Location $baseDir
    try {
        if ($subArgs) {
            & cmd.exe /c "`"$targetBat`" $subArgs"
        } else {
            & cmd.exe /c "`"$targetBat`""
        }
    } finally {
        Pop-Location
    }
    Write-Host ""
}
exit 0
