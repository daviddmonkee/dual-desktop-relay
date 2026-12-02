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
$force = ($tokens -contains "--force")

$skillDir = Join-Path $baseDir ".agents\skills\dual-relay"
$outDir = Join-Path $baseDir "outputs"

New-Item -ItemType Directory -Force -Path $skillDir | Out-Null
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

$geminiMd = @'
# 双端共享底座与交接契约 (Boot Protocol)

你正在参与一个双端接力工作流：
- **A 端（Antigravity 桌面端）**：负责本地改代码、跑命令和做验证。接手时只按 `HANDOFF.md` 标出的文件路径与行号范围读取，不要整文件盲读无关源码；如果当前只是方案讨论、脑暴或长文起草且不改本地文件，先提醒用户可切到 Gemini 端处理，把 Antigravity 额度留给编码。
- **B 端（Gemini 桌面端或网页版）**：负责需求拆解、架构讨论、代码审阅、测试用例设计和长文草稿。给出修改建议时尽量写明 `文件路径:起始行-结束行`，方便 Antigravity 回来后直接定位修改。

为保证切换客户端时不丢失上下文，每次会话请遵守以下约定：

## 1. 开工先看 `HANDOFF.md`
- 收到新任务或接力指令时，第一步先读取根目录 `HANDOFF.md`，确认当前目标、已完成事项、关键文件（及行号范围）和避坑记录。
- 需要查看具体细节时，只按 `HANDOFF.md` 里列出的切片或 `outputs/` 路径按需读取，不要凭空猜测历史进度。

## 2. 长内容放进 `outputs/`
- 超过 100 行的方案、代码草稿、调研笔记或阶段总结，不要直接塞进 `HANDOFF.md`。
- 请单独保存到 `outputs/YYYYMMDD-主题.md`（如果在无本地写权限的 Gemini 端，请输出完整正文让用户保存），`HANDOFF.md` 里只保留文件路径和一句简短摘要。

## 3. 串行操作，避免同时改文件
- 不要在两端同时修改同一个文件。在 Windows 下并行写入容易触发文件锁或 Google Drive 同步冲突。
- 切换客户端前，先确认当前端已经停止输出并完成保存。

## 4. 交接回执格式（不超过 80 行，每次覆盖写）
- **如果你是 Antigravity 桌面端**：收到“交接 / 限流 / 保存进度”等指令时，直接覆盖更新根目录的 `HANDOFF.md`。
- **如果你是 Gemini 桌面端或网页版**：本轮告一段落、准备切回 Antigravity 时，必须在回复末尾附带一段完整的 `HANDOFF.md` Markdown 代码块，方便用户复制后通过 `save-handoff.bat` 或 `watch-handoff.bat` 写回本地。

统一格式如下（`目标槽位` 为可选防串槽字段，多槽位切换时建议保留）：

```markdown
# 环境与任务回执 (HANDOFF)
- **最后执行端**：Gemini 桌面端 / 网页版
- **更新时间**：YYYY-MM-DD HH:MM
- **目标槽位**：default
- **当前总目标**：一句话说明正在推进的事情
- **已完成事项**：
  - [x] 具体完成项（长产出路径：`outputs/xxx.md`）
- **涉及关键文件**：
  - `path/to/file.ext:10-80` — 简述作用或改动点（标注行号范围可减少整文件盲读）
- **当前卡点与避坑**：已踩过的坑、环境限制或还没定下来的边界
- **下一步要做的事**：下一端接手后直接要做的第一件事
```
'@

$skillMd = @'
---
name: dual-relay
description: 当用户提到“交接”、“切客户端”、“额度不够”、“限流”、“保存进度”或“接着上次做”时触发，用于在 Antigravity 与 Gemini 桌面端/网页版之间同步任务状态，并按分工边界减少无效额度消耗。
---

# 双端接力执行规范 (Dual-Relay Skill)

## 场景 A：从 Antigravity 交给 Gemini（桌面端或网页版）
当用户要求保存进度、切换客户端，或提到 5 小时配额即将耗尽时，按以下顺序执行：

1. **整理当前进展**：梳理本轮修改过的文件、已经确认的结论和还没做完的步骤；`涉及关键文件` 尽量标注精确行号范围（例如 `src/app.ts:12-65`），方便 `pack-prompt.bat` 精确抽取切片，避免整文件塞进上下文。如果有超过 100 行的方案或长草稿，先单独保存到 `outputs/YYYYMMDD-主题.md`。
2. **覆盖更新 `HANDOFF.md`**：直接覆写根目录的 `HANDOFF.md`（总行数控制在 80 行以内，保留所有标准字段，`最后执行端` 填 `Antigravity 桌面端`），写清这一轮交给 Gemini 处理的纯分析、审阅或文档任务。
3. **附上唤醒口令**：在回复末尾输出下面这段固定格式的提示词代码块，方便用户直接复制粘贴到 `Alt + Space` 呼出的 Gemini 桌面端或 Gemini 网页版中（若未挂载 Google Drive，提示用户双击 `pack-prompt.bat` 一键打包带走）：

```text
请通过 @Google Drive 读取共享项目目录中的 `GEMINI.md` 和 `HANDOFF.md`（如果回执里提到了 `outputs/` 下的文件，也一并读取；如果没有挂载 Drive，请使用 `pack-prompt.bat` 打包粘贴或直接上传这两个文件）。请按 `GEMINI.md` 的约定，从 `HANDOFF.md` 的“下一步要做的事”接着推进。本轮结束时，请在回复最后附带一份更新后的完整 `HANDOFF.md` Markdown 代码块，方便我写回本地。
```

## 场景 B：从 Gemini 切回 Antigravity
当用户表示“回执已更新，继续”或类似指令时：
1. 先读取根目录最新的 `HANDOFF.md`，随后只按其中标出的文件路径和行号范围（以及引用的 `outputs/` 文件）定向读取，不要盲读无关整文件。
2. 用 2 到 3 句话确认当前进度和下一步动作，不重复复述大段历史背景，直接完成本地修改与命令验证。

## 场景 C：纯思考任务省额分流提醒
当用户在 Antigravity 中发起纯方案脑暴、长文起草或文档评审，且当前步骤不需要修改任何本地代码或执行本地命令时：
- 用一句话温和提醒用户：这类不改文件的讨论可以切到 Gemini 端推进，以保留 Antigravity 的 5 小时编码额度；由用户自行决定是否交接。
'@

$nowStr = Get-Date -Format "yyyy-MM-dd HH:mm"
$handoffMd = @"
# 环境与任务回执 (HANDOFF)
- **最后执行端**：初始化脚本
- **更新时间**：$nowStr
- **当前总目标**：在此填写当前正在推进的核心任务
- **已完成事项**：
  - [x] 部署 ``dual-desktop-relay`` 双端共享底座与交接契约
- **涉及关键文件**：
  - ``GEMINI.md`` — 双端共享协议与回执规范
  - ``.agents/skills/dual-relay/SKILL.md`` — Antigravity 交接技能
- **当前卡点与避坑**：无
- **下一步要做的事**：填写第一阶段的具体执行动作。
"@

$desktopPrompt = '请通过 @Google Drive 读取共享项目目录中的 `GEMINI.md` 和 `HANDOFF.md`（如果回执里提到了 `outputs/` 下的文件，也一并读取；如果没有挂载 Drive，请使用 `pack-prompt.bat` 打包粘贴或直接上传这两个文件）。请按 `GEMINI.md` 的约定，从 `HANDOFF.md` 的“下一步要做的事”接着推进。本轮结束时，请在回复最后附带一份更新后的完整 `HANDOFF.md` Markdown 代码块，方便我写回本地。'

function Write-ManagedFile {
    param(
        [string]$RelPath,
        [string]$Content,
        [bool]$ForceWrite
    )
    $fullPath = Join-Path $baseDir $RelPath
    $exists = Test-Path -LiteralPath $fullPath
    if ($exists -and -not $ForceWrite) {
        Write-Host "[已跳过，文件已存在] $RelPath" -ForegroundColor DarkGray
        return
    }
    $normalized = ($Content -replace "`r`n", "`n").TrimEnd() + "`n"
    [IO.File]::WriteAllText($fullPath, $normalized, $utf8NoBom)
    if ($exists) {
        Write-Host "[已覆盖] $RelPath" -ForegroundColor Yellow
    } else {
        Write-Host "[已创建] $RelPath" -ForegroundColor Green
    }
}

Write-Host "目标目录: $baseDir" -ForegroundColor Cyan
Write-ManagedFile -RelPath "GEMINI.md" -Content $geminiMd -ForceWrite $force
Write-ManagedFile -RelPath ".agents\skills\dual-relay\SKILL.md" -Content $skillMd -ForceWrite $force
Write-ManagedFile -RelPath "HANDOFF.md" -Content $handoffMd -ForceWrite $force

$gitkeepPath = Join-Path $outDir ".gitkeep"
if (-not (Test-Path -LiteralPath $gitkeepPath)) {
    [IO.File]::WriteAllText($gitkeepPath, "", $utf8NoBom)
    Write-Host "[已创建] outputs\.gitkeep" -ForegroundColor Green
}

$clipCopied = $false
for ($tryIdx = 0; $tryIdx -lt 2 -and -not $clipCopied; $tryIdx++) {
    try {
        Set-Clipboard -Value $desktopPrompt
        $clipCopied = $true
    } catch {
        Start-Sleep -Milliseconds 150
    }
}

Write-Host ""
Write-Host "==========================================" -ForegroundColor Green
Write-Host "  Dual Desktop Relay 初始化完成" -ForegroundColor Green
Write-Host "==========================================" -ForegroundColor Green
Write-Host "1. Antigravity 端：直接打开当前目录即可自动识别规则。"
if ($clipCopied) {
    Write-Host "2. Gemini 端：唤醒口令已复制到剪贴板！" -ForegroundColor Yellow
    Write-Host "   按 Alt + Space 呼出 Gemini 桌面端（或打开 Gemini 网页版），Ctrl + V 粘贴并关联 GEMINI.md 与 HANDOFF.md 即可。"
    Write-Host "   提示：如果未挂载 Google Drive，可双击 pack-prompt.bat 直接打包上下文。" -ForegroundColor DarkGray
} else {
    Write-Host "2. Gemini 端：未能写入系统剪贴板，请手动复制下方唤醒口令：" -ForegroundColor Yellow
    Write-Host $desktopPrompt
}
