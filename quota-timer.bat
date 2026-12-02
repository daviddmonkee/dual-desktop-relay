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

$durationMinutes = 300.0
$posArgs = New-Object System.Collections.Generic.List[string]
for ($i = 0; $i -lt $tokens.Count; $i++) {
    $t = $tokens[$i]
    if ($t -eq "--hours" -and ($i + 1) -lt $tokens.Count) {
        $durationMinutes = ([double]$tokens[$i + 1]) * 60.0
        $i++
    } elseif ($t -eq "--minutes" -and ($i + 1) -lt $tokens.Count) {
        $durationMinutes = [double]$tokens[$i + 1]
        $i++
    } elseif ($t -eq "--no-pause") {
        # 已在批处理层处理
    } else {
        $posArgs.Add($t)
    }
}

$quotaFile = Join-Path $baseDir ".relay-quota.json"

function Start-Cooldown {
    param([double]$Minutes)
    $now = [DateTimeOffset]::Now
    $resume = $now.AddMinutes($Minutes)
    $payload = [PSCustomObject]@{
        startedAt = $now.ToString("o")
        resumeAt = $resume.ToString("o")
        durationMinutes = $Minutes
    } | ConvertTo-Json
    $norm = ($payload -replace "`r`n", "`n").TrimEnd() + "`n"
    [IO.File]::WriteAllText($quotaFile, $norm, $utf8NoBom)
    Write-Host "[已记录] 本地冷却备忘已启动，预计恢复时间: $($resume.ToString('yyyy-MM-dd HH:mm'))" -ForegroundColor Green
    Write-Host "         冷却期间建议切到 Gemini 桌面端/网页版推进需求拆解、代码审阅或文档草稿。" -ForegroundColor Yellow
}

function Show-CooldownStatus {
    if (-not (Test-Path -LiteralPath $quotaFile)) {
        Write-Host "[状态] 当前没有本地冷却记录（实际配额状态以 Antigravity 客户端为准）。" -ForegroundColor Green
        return
    }
    $data = ([IO.File]::ReadAllText($quotaFile, [Text.Encoding]::UTF8)) | ConvertFrom-Json
    $resume = [DateTimeOffset]::Parse($data.resumeAt)
    $now = [DateTimeOffset]::Now
    $left = $resume - $now
    if ($left.TotalSeconds -le 0) {
        Write-Host "[状态] 预计冷却窗口已结束（原定 $($resume.ToString('yyyy-MM-dd HH:mm'))），可以切回 Antigravity 恢复编码。" -ForegroundColor Green
        Write-Host "       可执行 quota-timer.bat clear 清除本次记录。" -ForegroundColor DarkGray
    } else {
        $hrs = [int][Math]::Floor($left.TotalHours)
        $mins = $left.Minutes
        Write-Host "[状态] 处于本地记录的冷却窗口中，剩余约 ${hrs} 小时 ${mins} 分钟（预计 $($resume.ToString('yyyy-MM-dd HH:mm')) 恢复）。" -ForegroundColor Yellow
        Write-Host "       建议在此期间使用 Gemini 端处理方案讨论、单测用例设计或长文草稿，不占用编码额度。" -ForegroundColor DarkGray
    }
}

function Clear-Cooldown {
    if (Test-Path -LiteralPath $quotaFile) {
        Remove-Item -LiteralPath $quotaFile -Force
        Write-Host "[已清除] 本地冷却记录 .relay-quota.json 已删除。" -ForegroundColor Green
    } else {
        Write-Host "[提示] 当前本来就没有冷却记录。" -ForegroundColor DarkGray
    }
}

if ($posArgs.Count -gt 0) {
    $cmd = $posArgs[0].ToLowerInvariant()
    if ($cmd -eq "start") {
        Start-Cooldown -Minutes $durationMinutes
        exit 0
    } elseif ($cmd -eq "status") {
        Show-CooldownStatus
        exit 0
    } elseif ($cmd -eq "clear") {
        Clear-Cooldown
        exit 0
    } else {
        Write-Host "[错误] 未知子命令 [$cmd]，支持: start | status | clear" -ForegroundColor Red
        exit 1
    }
}

while ($true) {
    Write-Host ""
    Show-CooldownStatus
    Write-Host ""
    Write-Host "操作选项: [1] 刷新状态  [2] 记录开始 5 小时冷却  [3] 清除冷却记录  [0] 退出" -ForegroundColor Cyan
    $choice = (Read-Host "请输入选项").Trim()
    if ($choice -eq "0" -or $choice -eq "") {
        break
    } elseif ($choice -eq "1") {
        continue
    } elseif ($choice -eq "2") {
        Start-Cooldown -Minutes 300.0
    } elseif ($choice -eq "3") {
        Clear-Cooldown
    }
}
exit 0
