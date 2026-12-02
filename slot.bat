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

$noClip = $false
$posArgs = New-Object System.Collections.Generic.List[string]
foreach ($t in $tokens) {
    if ($t -eq "--no-clip") {
        $noClip = $true
    } elseif ($t -eq "--no-pause") {
        # 已在批处理层处理
    } else {
        $posArgs.Add($t)
    }
}

$slotsDir = Join-Path $baseDir ".handoff-slots"
$currentMarker = Join-Path $slotsDir ".current"
$handoffPath = Join-Path $baseDir "HANDOFF.md"

$desktopPrompt = '请通过 @Google Drive 读取共享项目目录中的 `GEMINI.md` 和 `HANDOFF.md`（如果回执里提到了 `outputs/` 下的文件，也一并读取；如果没有挂载 Drive，请使用 `pack-prompt.bat` 打包粘贴或直接上传这两个文件）。请按 `GEMINI.md` 的约定，从 `HANDOFF.md` 的“下一步要做的事”接着推进。本轮结束时，请在回复最后附带一份更新后的完整 `HANDOFF.md` Markdown 代码块，方便我写回本地。'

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

function Assert-SlotName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name) -or $Name -notmatch '^[\w\-\u4e00-\u9fa5]+$') {
        throw "槽位名 [$Name] 不合法，只允许字母、数字、下划线、短横线或中文。"
    }
}

function Get-CurrentSlotName {
    if (Test-Path -LiteralPath $currentMarker) {
        $n = ([IO.File]::ReadAllText($currentMarker, [Text.Encoding]::UTF8)).Trim()
        if (-not [string]::IsNullOrWhiteSpace($n) -and $n -match '^[\w\-\u4e00-\u9fa5]+$') {
            return $n
        }
    }
    return "default"
}

function Get-GoalSummary {
    param([string]$FilePath)
    if (-not (Test-Path -LiteralPath $FilePath)) { return "（无文件）" }
    $txt = [IO.File]::ReadAllText($FilePath, [Text.Encoding]::UTF8)
    foreach ($line in ($txt -split "`r?`n")) {
        if ($line -match '当前总目标\*\*：\s*(.+)$') {
            return $Matches[1].Trim()
        }
    }
    return "（未填写总目标）"
}

function Show-Slots {
    $curr = Get-CurrentSlotName
    New-Item -ItemType Directory -Force -Path $slotsDir | Out-Null
    $files = Get-ChildItem -LiteralPath $slotsDir -Filter "*.md" -File | Sort-Object Name

    Write-Host "当前任务槽位列表（* 为激活槽位）：" -ForegroundColor Cyan
    $listedCurr = $false
    foreach ($f in $files) {
        $name = [IO.Path]::GetFileNameWithoutExtension($f.Name)
        $isCurr = ($name -eq $curr)
        if ($isCurr) { $listedCurr = $true }
        $mark = if ($isCurr) { "*" } else { " " }
        $goalPath = if ($isCurr -and (Test-Path -LiteralPath $handoffPath)) { $handoffPath } else { $f.FullName }
        $goal = Get-GoalSummary -FilePath $goalPath
        $color = if ($isCurr) { "Green" } else { "White" }
        Write-Host ("  {0} {1,-18} | 目标: {2}" -f $mark, $name, $goal) -ForegroundColor $color
    }
    if (-not $listedCurr) {
        $goal = Get-GoalSummary -FilePath $handoffPath
        Write-Host ("  * {0,-18} | 目标: {1}" -f $curr, $goal) -ForegroundColor Green
    }
}

function Save-Slot {
    param([string]$Name)
    Assert-SlotName -Name $Name
    if (-not (Test-Path -LiteralPath $handoffPath)) {
        Write-Host "[错误] 根目录缺少 HANDOFF.md，无法保存槽位。" -ForegroundColor Red
        exit 1
    }
    New-Item -ItemType Directory -Force -Path $slotsDir | Out-Null
    $dest = Join-Path $slotsDir "$Name.md"
    $raw = ([IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8) -replace "`r`n", "`n").TrimEnd() + "`n"
    Write-AtomicUtf8File -TargetPath $dest -Content $raw
    [IO.File]::WriteAllText($currentMarker, $Name, $utf8NoBom)
    Write-Host "[成功] 已将当前 HANDOFF.md 保存到槽位 [$Name]。" -ForegroundColor Green
}

function Use-Slot {
    param([string]$Name)
    Assert-SlotName -Name $Name
    New-Item -ItemType Directory -Force -Path $slotsDir | Out-Null
    $oldName = Get-CurrentSlotName

    if (Test-Path -LiteralPath $handoffPath) {
        $oldSlotFile = Join-Path $slotsDir "$oldName.md"
        $oldRaw = ([IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8) -replace "`r`n", "`n").TrimEnd() + "`n"
        Write-AtomicUtf8File -TargetPath $oldSlotFile -Content $oldRaw
    }

    $targetSlotFile = Join-Path $slotsDir "$Name.md"
    if (Test-Path -LiteralPath $targetSlotFile) {
        $targetRaw = ([IO.File]::ReadAllText($targetSlotFile, [Text.Encoding]::UTF8) -replace "`r`n", "`n").TrimEnd() + "`n"
        Write-AtomicUtf8File -TargetPath $handoffPath -Content $targetRaw
        Write-Host "[成功] 已从槽位 [$oldName] 切换到已有槽位 [$Name]。" -ForegroundColor Green
    } else {
        $nowStr = Get-Date -Format "yyyy-MM-dd HH:mm"
        $template = @"
# 环境与任务回执 (HANDOFF)
- **最后执行端**：槽位初始化 [$Name]
- **更新时间**：$nowStr
- **目标槽位**：$Name
- **当前总目标**：在此填写槽位 [$Name] 的核心任务
- **已完成事项**：
  - [x] 创建任务槽位 [$Name]
- **涉及关键文件**：
  - ``HANDOFF.md`` — 当前槽位状态快照
- **当前卡点与避坑**：无
- **下一步要做的事**：填写该分支任务的第一个执行动作。
"@
        $normTpl = ($template -replace "`r`n", "`n").TrimEnd() + "`n"
        Write-AtomicUtf8File -TargetPath $handoffPath -Content $normTpl
        Write-AtomicUtf8File -TargetPath $targetSlotFile -Content $normTpl
        Write-Host "[成功] 已新建并切换到槽位 [$Name]（原进度已保存在 [$oldName]）。" -ForegroundColor Green
    }

    [IO.File]::WriteAllText($currentMarker, $Name, $utf8NoBom)

    if (-not $noClip) {
        $clipOk = $false
        for ($i = 0; $i -lt 2 -and -not $clipOk; $i++) {
            try {
                Set-Clipboard -Value $desktopPrompt
                $clipOk = $true
            } catch {
                Start-Sleep -Milliseconds 150
            }
        }
        if ($clipOk) {
            Write-Host "       唤醒口令已同步复制到剪贴板。" -ForegroundColor Yellow
        }
    }
}

if ($posArgs.Count -gt 0) {
    $cmd = $posArgs[0].ToLowerInvariant()
    if ($cmd -eq "list") {
        Show-Slots
        exit 0
    } elseif ($cmd -eq "save") {
        if ($posArgs.Count -lt 2) {
            Write-Host "[错误] 用法: slot.bat save <槽位名>" -ForegroundColor Red
            exit 1
        }
        Save-Slot -Name $posArgs[1]
        exit 0
    } elseif ($cmd -eq "use") {
        if ($posArgs.Count -lt 2) {
            Write-Host "[错误] 用法: slot.bat use <槽位名>" -ForegroundColor Red
            exit 1
        }
        Use-Slot -Name $posArgs[1]
        exit 0
    } else {
        Write-Host "[错误] 未知子命令 [$cmd]，支持: list | save <name> | use <name>" -ForegroundColor Red
        exit 1
    }
}

while ($true) {
    Write-Host ""
    Show-Slots
    Write-Host ""
    Write-Host "操作选项: [1] 切换/新建槽位  [2] 保存当前到指定槽位  [0] 退出" -ForegroundColor Cyan
    $choice = (Read-Host "请输入选项").Trim()
    if ($choice -eq "0" -or $choice -eq "") {
        break
    } elseif ($choice -eq "1") {
        $name = (Read-Host "输入要切换或新建的槽位名（例如 feature-ui）").Trim()
        if ($name) { Use-Slot -Name $name }
    } elseif ($choice -eq "2") {
        $name = (Read-Host "输入保存的槽位名").Trim()
        if ($name) { Save-Slot -Name $name }
    }
}
exit 0
