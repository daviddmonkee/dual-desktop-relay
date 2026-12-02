$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$repoRoot = Split-Path -Parent $PSScriptRoot
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$sandboxDir = Join-Path $env:TEMP ("dual relay sandbox " + [guid]::NewGuid().ToString("N").Substring(0, 8))
$testRoot = Join-Path $sandboxDir "proj 测试空间"
$oldClip = $null
try { $oldClip = Get-Clipboard -Raw -ErrorAction SilentlyContinue } catch {}

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )
    if (-not $Condition) {
        throw "ASSERTION FAILED: $Message"
    }
}

function Has-Utf8Bom {
    param([string]$FilePath)
    $bytes = [IO.File]::ReadAllBytes($FilePath)
    return ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
}

function Test-Case {
    param(
        [int]$Index,
        [string]$Name,
        [scriptblock]$Body
    )
    Write-Host "[$Index/25] $Name ..." -NoNewline
    & $Body
    Write-Host " PASS" -ForegroundColor Green
}

try {
    $allBats = @(
        "relay.bat",
        "init-dual-relay.bat",
        "save-handoff.bat",
        "watch-handoff.bat",
        "pack-prompt.bat",
        "slot.bat",
        "rollback-handoff.bat",
        "quota-timer.bat"
    )

    # 1. 仓库编码、行尾与语法防踩坑检查
    Test-Case 1 "仓库编码、CRLF 批处理行尾与引号安全体检" {
        foreach ($bat in $allBats) {
            $p = Join-Path $repoRoot $bat
            Assert-True (Test-Path -LiteralPath $p) "缺少脚本文件: $bat"
            Assert-True (-not (Has-Utf8Bom $p)) "$bat 不应包含 UTF-8 BOM"
            $raw = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)
            Assert-True ($raw.Contains("`r`n")) "$bat 必须使用 CRLF 行尾"
            $strippedCrlf = $raw.Replace("`r`n", "")
            Assert-True (-not $strippedCrlf.Contains("`n")) "$bat 不应混用单独的 LF 行尾"

            $psPart = $raw.Substring($raw.IndexOf("###PS_BEGIN###"))
            $psNoHere = [regex]::Replace($psPart, "(?s)@'.*?'@", "")
            foreach ($line in ($psNoHere -split "`r?`n")) {
                if ($line -match '^\s*Write-Host\s+"') {
                    Assert-True ($line -notmatch '[\u201C\u201D]') "$bat 中的 Write-Host 双引号字符串包含中文弯引号: $line"
                }
            }
        }

        $docFiles = @(
            "GEMINI.md",
            "HANDOFF.md",
            "README.md",
            "README.en.md",
            "CHANGELOG.md",
            "examples\01-antigravity-handoff.md",
            "examples\02-gemini-return-handoff.md",
            ".agents\skills\dual-relay\SKILL.md",
            ".gitattributes",
            ".gitignore"
        )
        foreach ($doc in $docFiles) {
            $p = Join-Path $repoRoot $doc
            Assert-True (Test-Path -LiteralPath $p) "缺少文件: $doc"
            Assert-True (-not (Has-Utf8Bom $p)) "$doc 不应包含 UTF-8 BOM"
        }
    }

    New-Item -ItemType Directory -Force -Path $testRoot | Out-Null
    foreach ($bat in $allBats) {
        Copy-Item (Join-Path $repoRoot $bat) $testRoot
    }

    # 2. 含空格与中文路径初始化、幂等跳过与 --force 覆盖测试
    Test-Case 2 "含空格中文路径初始化、防误覆盖与 --force 重置" {
        Push-Location $testRoot
        try {
            & cmd.exe /c "init-dual-relay.bat --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "init-dual-relay.bat 首次运行退出码非 0: $LASTEXITCODE"
        } finally {
            Pop-Location
        }

        foreach ($rel in @("GEMINI.md", ".agents\skills\dual-relay\SKILL.md", "HANDOFF.md", "outputs\.gitkeep")) {
            $p = Join-Path $testRoot $rel
            Assert-True (Test-Path -LiteralPath $p) "未生成 $rel"
            Assert-True (-not (Has-Utf8Bom $p)) "生成的 $rel 含 UTF-8 BOM"
        }

        $gRepo = [IO.File]::ReadAllText((Join-Path $repoRoot "GEMINI.md"), [Text.Encoding]::UTF8)
        $gGen  = [IO.File]::ReadAllText((Join-Path $testRoot "GEMINI.md"), [Text.Encoding]::UTF8)
        $sRepo = [IO.File]::ReadAllText((Join-Path $repoRoot ".agents\skills\dual-relay\SKILL.md"), [Text.Encoding]::UTF8)
        $sGen  = [IO.File]::ReadAllText((Join-Path $testRoot ".agents\skills\dual-relay\SKILL.md"), [Text.Encoding]::UTF8)
        Assert-True ($gRepo -eq $gGen) "生成的 GEMINI.md 与仓库不一致"
        Assert-True ($sRepo -eq $sGen) "生成的 SKILL.md 与仓库不一致"

        $handoffPath = Join-Path $testRoot "HANDOFF.md"
        [IO.File]::WriteAllText($handoffPath, "# 环境与任务回执 (HANDOFF)`nCUSTOM_KEEP_MARKER`n", $utf8NoBom)
        Push-Location $testRoot
        try {
            & cmd.exe /c "init-dual-relay.bat --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "二次初始化失败"
        } finally {
            Pop-Location
        }
        $afterSecond = [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8)
        Assert-True ($afterSecond -match "CUSTOM_KEEP_MARKER") "二次运行误覆盖了已有 HANDOFF.md"

        Push-Location $testRoot
        try {
            & cmd.exe /c 'init-dual-relay.bat "--force" --no-pause' | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "--force 重置失败"
        } finally {
            Pop-Location
        }
        $afterForce = [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8)
        Assert-True ($afterForce -notmatch "CUSTOM_KEEP_MARKER") "--force 未覆盖 HANDOFF.md"
    }

    # 3. 模拟 A 端（Antigravity）限流交接与大块产出外置
    Test-Case 3 "模拟 Antigravity 交接写盘与 outputs/ 长文外置" {
        $outPlan = Join-Path $testRoot "outputs\20261201-plan.md"
        $planLines = @("# 详细架构设计方案") + (1..120 | ForEach-Object { "- 设计细节第 $_ 条" })
        [IO.File]::WriteAllText($outPlan, ($planLines -join "`n") + "`n", $utf8NoBom)

        $aHandoff = @'
# 环境与任务回执 (HANDOFF)
- **最后执行端**：Antigravity 桌面端
- **更新时间**：2026-12-01 22:30
- **当前总目标**：开发双端同步模拟测试套件
- **已完成事项**：
  - [x] 完成方案拆解（产出路径：`outputs/20261201-plan.md`）
- **涉及关键文件**：
  - `outputs/20261201-plan.md` — 超过 100 行的详细方案
- **当前卡点与避坑**：5 小时限流即将触发，交由 Gemini 端继续审阅方案
- **下一步要做的事**：审阅 `outputs/20261201-plan.md` 并给出边界测试用例。
'@
        $handoffPath = Join-Path $testRoot "HANDOFF.md"
        [IO.File]::WriteAllText($handoffPath, ($aHandoff -replace "`r`n", "`n") + "`n", $utf8NoBom)

        $lineCount = ([IO.File]::ReadAllLines($handoffPath, [Text.Encoding]::UTF8)).Count
        Assert-True ($lineCount -le 80) "A 端写入的 HANDOFF.md 超过 80 行: $lineCount"
        Assert-True (Test-Path -LiteralPath $outPlan) "引用的 outputs/20261201-plan.md 不存在"
    }

    # 4. 模拟 B 端非法剪贴板文本拦截
    Test-Case 4 "模拟 save-handoff.bat 拦截无效剪贴板文本" {
        $invalidFile = Join-Path $testRoot "invalid clip.txt"
        [IO.File]::WriteAllText($invalidFile, "这是一段普通聊天复制，没有任何回执结构", $utf8NoBom)
        Push-Location $testRoot
        try {
            & cmd.exe /c "save-handoff.bat --from `"$invalidFile`" --no-pause" | Out-Null
            $rc = $LASTEXITCODE
        } finally {
            Pop-Location
        }
        Assert-True ($rc -ne 0) "无效文本未被拦截"
        $handoffContent = [IO.File]::ReadAllText((Join-Path $testRoot "HANDOFF.md"), [Text.Encoding]::UTF8)
        Assert-True ($handoffContent -match "Antigravity 桌面端") "拦截失败导致原 HANDOFF.md 被修改"
    }

    # 5. 模拟 B 端带代码围栏的合法回执写回与旧版备份
    Test-Case 5 "模拟 Gemini 围栏回执剥离写回与 .handoff.bak 备份" {
        $validFile = Join-Path $testRoot "valid clip.txt"
        $validText = @'
```markdown
# 环境与任务回执 (HANDOFF)
- **最后执行端**：Gemini 桌面端
- **更新时间**：2026-12-01 22:32
- **当前总目标**：开发双端同步模拟测试套件
- **已完成事项**：
  - [x] 完成 `outputs/20261201-plan.md` 边界用例补充
- **涉及关键文件**：
  - `outputs/20261201-plan.md` — 已增补异常处理建议
- **当前卡点与避坑**：注意批处理必须保持 CRLF 行尾
- **下一步要做的事**：切回 Antigravity 落地测试代码。
```
'@
        [IO.File]::WriteAllText($validFile, $validText, $utf8NoBom)
        Push-Location $testRoot
        try {
            & cmd.exe /c "save-handoff.bat --from `"$validFile`" --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "合法回执写入失败: $LASTEXITCODE"
        } finally {
            Pop-Location
        }

        $handoffPath = Join-Path $testRoot "HANDOFF.md"
        $bakPath = Join-Path $testRoot ".handoff.bak"
        Assert-True (-not (Has-Utf8Bom $handoffPath)) "写回的 HANDOFF.md 含 BOM"
        $saved = [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8)
        $bak = [IO.File]::ReadAllText($bakPath, [Text.Encoding]::UTF8)
        Assert-True ($saved -notmatch '```') "未剥离 Markdown 代码围栏"
        Assert-True ($saved -match "Gemini 桌面端") "未写入新回执内容"
        Assert-True ($bak -match "Antigravity 桌面端") "备份 .handoff.bak 未保留上一版内容"
    }

    # 6. 模拟超过 80 行触发警告提示
    Test-Case 6 "模拟超 80 行回执写回触发精简提醒" {
        $longFile = Join-Path $testRoot "long clip.txt"
        $longLines = @("# 环境与任务回执 (HANDOFF)", "- **当前总目标**：超长提醒测试") + (1..83 | ForEach-Object { "- 冗余条目 $_" })
        [IO.File]::WriteAllText($longFile, ($longLines -join "`n"), $utf8NoBom)
        Push-Location $testRoot
        try {
            $out = & cmd.exe /c "save-handoff.bat --from `"$longFile`" --no-pause" 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "超长回执写入返回异常: $LASTEXITCODE"
        } finally {
            Pop-Location
        }
        $outText = ($out | Out-String)
        Assert-True ($outText -match "80") "未触发超过 80 行提醒，实际输出: $outText"
    }

    # 7. 模拟 watch-handoff.bat 自动监听、过滤伪造内容并自动写回
    Test-Case 7 "模拟 watch-handoff.bat 监听剪贴板过滤误触并自动写回" {
        $handoffPath = Join-Path $testRoot "HANDOFF.md"
        [IO.File]::WriteAllText($handoffPath, "# 环境与任务回执 (HANDOFF)`nWATCH_BEFORE_MARKER`n", $utf8NoBom)

        $clipFile = Join-Path $testRoot "mock clipboard.txt"
        [IO.File]::WriteAllText($clipFile, "# 环境与任务回执 (HANDOFF)`n- **最后执行端**：启动前残留`n- **下一步要做的事**：不应写入", $utf8NoBom)

        $proc = Start-Process -FilePath "cmd.exe" `
            -ArgumentList "/c", "watch-handoff.bat --watch-file `"$clipFile`" --poll-ms 100 --max-polls 40 --no-pause" `
            -WorkingDirectory $testRoot `
            -WindowStyle Hidden `
            -PassThru

        Start-Sleep -Milliseconds 500
        $mid1 = [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8)
        Assert-True ($mid1 -match "WATCH_BEFORE_MARKER") "启动基线被误触发写入"

        [IO.File]::WriteAllText($clipFile, "今天聊一下 HANDOFF 的设计思路，不包含回执字段", $utf8NoBom)
        Start-Sleep -Milliseconds 450
        $mid2 = [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8)
        Assert-True ($mid2 -match "WATCH_BEFORE_MARKER") "缺少结构的伪造文本误触发了写入"

        $watchValid = @'
```markdown
# 环境与任务回执 (HANDOFF)
- **最后执行端**：Gemini 网页版
- **更新时间**：2026-12-01 22:35
- **当前总目标**：验证自动监听闭环
- **已完成事项**：
  - [x] 通过 watch-handoff.bat 自动写回测试
- **涉及关键文件**：
  - `watch-handoff.bat` — 自动监听写回脚本
- **当前卡点与避坑**：无
- **下一步要做的事**：由 Antigravity 恢复接管并核验最终状态。
```
'@
        [IO.File]::WriteAllText($clipFile, $watchValid, $utf8NoBom)

        $exited = $proc.WaitForExit(10000)
        Assert-True $exited "watch-handoff.bat 测试进程超时未退出"
        Assert-True ($proc.ExitCode -eq 0) "watch-handoff.bat 退出码非 0: $($proc.ExitCode)"

        $afterWatch = [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8)
        $afterBak = [IO.File]::ReadAllText((Join-Path $testRoot ".handoff.bak"), [Text.Encoding]::UTF8)
        Assert-True ($afterWatch -match "Gemini 网页版") "watch-handoff.bat 未自动写回最新回执"
        Assert-True ($afterWatch -notmatch '```') "watch-handoff.bat 未剥离代码围栏"
        Assert-True ($afterBak -match "WATCH_BEFORE_MARKER") "watch-handoff.bat 未备份旧版到 .handoff.bak"
    }

    # 8. 模拟 A 端（Antigravity）切回接管完整状态核验
    Test-Case 8 "模拟 Antigravity 切回恢复接管完整字段核验" {
        $finalHandoff = [IO.File]::ReadAllText((Join-Path $testRoot "HANDOFF.md"), [Text.Encoding]::UTF8)
        Assert-True ($finalHandoff -match "最后执行端") "缺少 最后执行端 字段"
        Assert-True ($finalHandoff -match "涉及关键文件") "缺少 涉及关键文件 字段"
        Assert-True ($finalHandoff -match "下一步要做的事") "缺少 下一步要做的事 字段"
        Assert-True ($finalHandoff -match "watch-handoff\.bat") "缺少关键文件引用"
    }

    # 9. 模拟 pack-prompt.bat 无 Google Drive 一键打包与大文件保护
    Test-Case 9 "模拟 pack-prompt.bat 无 Drive 打包与 300 行大文件保护" {
        $smallPath = Join-Path $testRoot "outputs\small-note.md"
        $hugePath = Join-Path $testRoot "outputs\huge-log.md"
        [IO.File]::WriteAllText($smallPath, ((1..20 | ForEach-Object { "SMALL_LINE_$_" }) -join "`n") + "`n", $utf8NoBom)
        [IO.File]::WriteAllText($hugePath, ((1..330 | ForEach-Object { "HUGE_LINE_$_" }) -join "`n") + "`n", $utf8NoBom)

        $packHandoff = @'
# 环境与任务回执 (HANDOFF)
- **最后执行端**：Antigravity 桌面端
- **更新时间**：2026-12-01 22:45
- **当前总目标**：测试无 Drive 提示词打包
- **已完成事项**：
  - [x] 输出笔记（`outputs/small-note.md`）与长日志（`outputs/huge-log.md`）
- **涉及关键文件**：
  - `outputs/small-note.md` — 精简上下文
  - `outputs/huge-log.md` — 超过 300 行的大文件
- **当前卡点与避坑**：无
- **下一步要做的事**：直接根据内联内容继续分析。
'@
        [IO.File]::WriteAllText((Join-Path $testRoot "HANDOFF.md"), ($packHandoff -replace "`r`n", "`n") + "`n", $utf8NoBom)

        $outPack = Join-Path $testRoot "packed prompt.txt"
        Push-Location $testRoot
        try {
            & cmd.exe /c "pack-prompt.bat --out `"$outPack`" --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "pack-prompt.bat 执行失败: $LASTEXITCODE"
        } finally {
            Pop-Location
        }

        Assert-True (Test-Path -LiteralPath $outPack) "未生成打包输出文件"
        $packedTxt = [IO.File]::ReadAllText($outPack, [Text.Encoding]::UTF8)
        Assert-True ($packedTxt -match "Boot Protocol") "打包结果缺少 GEMINI.md 内容"
        Assert-True ($packedTxt -match "测试无 Drive 提示词打包") "打包结果缺少 HANDOFF.md 内容"
        Assert-True ($packedTxt -match "SMALL_LINE_20") "未内联小于 300 行的 outputs/small-note.md"
        Assert-True ($packedTxt -notmatch "HUGE_LINE_330") "错误内联了超过 300 行的大文件正文"
        Assert-True ($packedTxt -match "超过 300 行") "缺少大文件跳过提示"
    }

    # 10. 模拟 slot.bat 多任务槽位切换与防串台
    Test-Case 10 "模拟 slot.bat 多任务槽位切换与防串台" {
        $handoffPath = Join-Path $testRoot "HANDOFF.md"
        [IO.File]::WriteAllText($handoffPath, "# 环境与任务回执 (HANDOFF)`n- **当前总目标**：SLOT_DEFAULT_BODY`n", $utf8NoBom)

        Push-Location $testRoot
        try {
            & cmd.exe /c "slot.bat use feature-ui --no-clip --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "切换到新槽位 feature-ui 失败"

            $uiTxt = [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8)
            Assert-True ($uiTxt -match "feature-ui") "未生成 feature-ui 槽位模板"
            [IO.File]::WriteAllText($handoffPath, "# 环境与任务回执 (HANDOFF)`n- **当前总目标**：SLOT_UI_BODY`n", $utf8NoBom)

            & cmd.exe /c "slot.bat use default --no-clip --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "切回 default 槽位失败"
            $backDefault = [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8)
            Assert-True ($backDefault -match "SLOT_DEFAULT_BODY") "切回 default 后数据丢失或串台"

            & cmd.exe /c "slot.bat use feature-ui --no-clip --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "再次切回 feature-ui 失败"
            $backUi = [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8)
            Assert-True ($backUi -match "SLOT_UI_BODY") "切回 feature-ui 后数据丢失或串台"

            $listOut = (& cmd.exe /c "slot.bat list --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0) "slot.bat list 失败"
            Assert-True ($listOut -match "default" -and $listOut -match "\*\s+feature-ui") "slot.bat list 输出缺少激活标记"
        } finally {
            Pop-Location
        }
    }

    # 11. 模拟槽位级历史快照与 rollback-handoff.bat 回滚
    Test-Case 11 "模拟 .handoff-history/<slot>/ 历史快照与 rollback-handoff.bat 回滚" {
        $histRoot = Join-Path $testRoot ".handoff-history"
        if (Test-Path -LiteralPath $histRoot) {
            Remove-Item -LiteralPath $histRoot -Recurse -Force
        }
        Push-Location $testRoot
        try {
            & cmd.exe /c "slot.bat use default --no-clip --no-pause" | Out-Null
        } finally { Pop-Location }

        $handoffPath = Join-Path $testRoot "HANDOFF.md"
        [IO.File]::WriteAllText($handoffPath, "# 环境与任务回执 (HANDOFF)`n- **当前总目标**：REV_0`n", $utf8NoBom)

        foreach ($rev in @("REV_1", "REV_2", "REV_3")) {
            Start-Sleep -Milliseconds 30
            $f = Join-Path $testRoot "$rev.txt"
            [IO.File]::WriteAllText($f, "# 环境与任务回执 (HANDOFF)`n- **当前总目标**：$rev`n", $utf8NoBom)
            Push-Location $testRoot
            try {
                & cmd.exe /c "save-handoff.bat --from `"$f`" --no-pause" | Out-Null
                Assert-True ($LASTEXITCODE -eq 0) "写入 $rev 失败"
            } finally {
                Pop-Location
            }
        }

        $defaultHistDir = Join-Path $histRoot "default"
        Assert-True (Test-Path -LiteralPath $defaultHistDir) "未创建 .handoff-history\default 目录"
        $histFiles = @(Get-ChildItem -LiteralPath $defaultHistDir -Filter "*-HANDOFF.md")
        Assert-True ($histFiles.Count -eq 3) "default 槽位历史快照数量预期为 3，实际为 $($histFiles.Count)"

        Push-Location $testRoot
        try {
            $rbList = (& cmd.exe /c "rollback-handoff.bat --list --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0 -and $rbList -match "REV_2") "rollback-handoff.bat --list 输出异常"

            & cmd.exe /c "rollback-handoff.bat --index 2 --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "rollback-handoff.bat --index 2 失败"
        } finally {
            Pop-Location
        }

        $restored = [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8)
        $bakBeforeRollback = [IO.File]::ReadAllText((Join-Path $testRoot ".handoff.bak"), [Text.Encoding]::UTF8)
        Assert-True ($restored -match "REV_1") "未回滚到预期版本 REV_1"
        Assert-True ($bakBeforeRollback -match "REV_3") "回滚前未将 REV_3 备份到 .handoff.bak"
    }

    # 12. 模拟 --git-commit 仅提交 HANDOFF.md 不污染暂存区与脏工作区
    Test-Case 12 "模拟 --git-commit 隔离提交 HANDOFF.md 不污染工作区" {
        $gitDir = Join-Path $testRoot "git-iso-repo"
        New-Item -ItemType Directory -Force -Path $gitDir | Out-Null
        Copy-Item (Join-Path $repoRoot "save-handoff.bat") $gitDir

        Push-Location $gitDir
        try {
            & git init -b main | Out-Null
            & git config user.name "Relay Tester"
            & git config user.email "tester@example.com"

            [IO.File]::WriteAllText((Join-Path $gitDir "HANDOFF.md"), "# 环境与任务回执 (HANDOFF)`n- **当前总目标**：GIT_BASE`n", $utf8NoBom)
            [IO.File]::WriteAllText((Join-Path $gitDir "dirty.txt"), "base dirty`n", $utf8NoBom)
            [IO.File]::WriteAllText((Join-Path $gitDir "staged.txt"), "base staged`n", $utf8NoBom)
            & git add . | Out-Null
            & git commit -m "chore: init test repo" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "测试 Git 仓库初始提交失败"

            [IO.File]::WriteAllText((Join-Path $gitDir "dirty.txt"), "modified dirty`n", $utf8NoBom)
            [IO.File]::WriteAllText((Join-Path $gitDir "staged.txt"), "modified staged`n", $utf8NoBom)
            & git add staged.txt | Out-Null

            $newHandoffFile = Join-Path $testRoot "git new handoff.txt"
            [IO.File]::WriteAllText($newHandoffFile, "# 环境与任务回执 (HANDOFF)`n- **最后执行端**：Gemini 桌面端`n- **当前总目标**：GIT_COMMIT_ONLY_HANDOFF`n", $utf8NoBom)

            & cmd.exe /c "save-handoff.bat --from `"$newHandoffFile`" --git-commit --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "save-handoff.bat --git-commit 失败"

            $headFiles = ((& git show --name-only --pretty="" HEAD) | Out-String).Trim()
            Assert-True ($headFiles -eq "HANDOFF.md") "HEAD 提交包含了额外文件: [$headFiles]"

            $stillStaged = ((& git diff --cached --name-only) | Out-String).Trim()
            $stillDirty = ((& git diff --name-only) | Out-String).Trim()
            Assert-True ($stillStaged -eq "staged.txt") "暂存区 staged.txt 被误提交或丢失: [$stillStaged]"
            Assert-True ($stillDirty -eq "dirty.txt") "工作区 dirty.txt 被误提交或丢失: [$stillDirty]"
        } finally {
            Pop-Location
        }
    }

    # 13. 模拟 pack-prompt.bat 精确行号代码切片抽取与防路径穿越
    Test-Case 13 "模拟 pack-prompt.bat 精确行号切片与防路径穿越" {
        $outsideFile = Join-Path $sandboxDir "outside-secret.txt"
        [IO.File]::WriteAllText($outsideFile, "TOP_SECRET_OUTSIDE_1`nTOP_SECRET_OUTSIDE_2`n", $utf8NoBom)

        $srcDir = Join-Path $testRoot "src"
        New-Item -ItemType Directory -Force -Path $srcDir | Out-Null
        $demoLines = 1..100 | ForEach-Object { "DEMO_LINE_$_" }
        [IO.File]::WriteAllText((Join-Path $srcDir "demo.ts"), ($demoLines -join "`n") + "`n", $utf8NoBom)

        $sliceHandoff = @'
# 环境与任务回执 (HANDOFF)
- **最后执行端**：Antigravity 桌面端
- **更新时间**：2026-12-01 23:20
- **当前总目标**：测试精准代码切片
- **已完成事项**：
  - [x] 定位核心函数区间
- **涉及关键文件**：
  - `src/demo.ts:10-25` — 目标区间
  - `../outside-secret.txt:1-2` — 非法越界路径测试
- **当前卡点与避坑**：无
- **下一步要做的事**：只审阅 L10-L25 并给出修改建议。
'@
        [IO.File]::WriteAllText((Join-Path $testRoot "HANDOFF.md"), ($sliceHandoff -replace "`r`n", "`n") + "`n", $utf8NoBom)

        $sliceOut = Join-Path $testRoot "packed slice.txt"
        Push-Location $testRoot
        try {
            & cmd.exe /c "pack-prompt.bat --out `"$sliceOut`" --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "pack-prompt.bat 切片执行失败"
        } finally {
            Pop-Location
        }

        $sliceTxt = [IO.File]::ReadAllText($sliceOut, [Text.Encoding]::UTF8)
        Assert-True ($sliceTxt -match "10 \| DEMO_LINE_10") "缺少第 10 行切片内容"
        Assert-True ($sliceTxt -match "25 \| DEMO_LINE_25") "缺少第 25 行切片内容"
        Assert-True ($sliceTxt -notmatch "\bDEMO_LINE_9\b") "切片错误包含区间外的第 9 行"
        Assert-True ($sliceTxt -notmatch "\bDEMO_LINE_26\b") "切片错误包含区间外的第 26 行"
        Assert-True ($sliceTxt -notmatch "TOP_SECRET_OUTSIDE") "路径穿越防护失效，泄露了外部文件"
    }

    # 14. 模拟 pack-prompt.bat Token 估算与 --budget 超预算提示
    Test-Case 14 "模拟 pack-prompt.bat Token 估算与 --budget 超预算提醒" {
        $budgetOutFile = Join-Path $testRoot "packed budget.txt"
        Push-Location $testRoot
        try {
            $budgetStdout = (& cmd.exe /c "pack-prompt.bat --out `"$budgetOutFile`" --budget 500 --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0) "pack-prompt.bat --budget 执行失败"
        } finally {
            Pop-Location
        }
        Assert-True ($budgetStdout -match "tokens") "输出缺少 tokens 粗略估算信息"
        Assert-True ($budgetStdout -match "超过预设预算") "未触发 --budget 500 超预算提醒: $budgetStdout"
    }

    # 15. 模拟 quota-timer.bat 纯本地冷却计时备忘全生命周期
    Test-Case 15 "模拟 quota-timer.bat 纯本地冷却计时全生命周期" {
        $quotaJson = Join-Path $testRoot ".relay-quota.json"
        if (Test-Path -LiteralPath $quotaJson) { Remove-Item -LiteralPath $quotaJson -Force }

        Push-Location $testRoot
        try {
            $st0 = (& cmd.exe /c "quota-timer.bat status --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0 -and $st0 -match "没有本地冷却记录") "初始状态检测异常: $st0"

            & cmd.exe /c "quota-timer.bat start --hours 5 --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $quotaJson)) "start 未生成 .relay-quota.json"

            $st1 = (& cmd.exe /c "quota-timer.bat status --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0 -and $st1 -match "冷却窗口中") "冷却中状态输出异常: $st1"

            & cmd.exe /c "quota-timer.bat start --hours -0.1 --no-pause" | Out-Null
            $st2 = (& cmd.exe /c "quota-timer.bat status --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0 -and $st2 -match "冷却窗口已结束") "到期状态判断异常: $st2"

            & cmd.exe /c "quota-timer.bat clear --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0 -and -not (Test-Path -LiteralPath $quotaJson)) "clear 未删除 .relay-quota.json"

            $st3 = (& cmd.exe /c "quota-timer.bat status --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0 -and $st3 -match "没有本地冷却记录") "clear 后状态异常: $st3"
        } finally {
            Pop-Location
        }
    }

    # 16. 回归测试：拦截 pack-prompt 输出回流 save-handoff 与拦截空参数 --from
    Test-Case 16 "回归测试：save-handoff 拦截打包提示词误写回与缺值参数" {
        $handoffPath = Join-Path $testRoot "HANDOFF.md"
        [IO.File]::WriteAllText($handoffPath, "# 环境与任务回执 (HANDOFF)`n- **当前总目标**：KEEP_BEFORE_PACK_GUARD`n", $utf8NoBom)

        $packedSample = Join-Path $testRoot "packed sample.txt"
        & cmd.exe /c "pushd `"$testRoot`" && pack-prompt.bat --out `"$packedSample`" --no-pause && popd" | Out-Null
        Assert-True ($LASTEXITCODE -eq 0) "生成打包样本失败"

        Push-Location $testRoot
        try {
            & cmd.exe /c "save-handoff.bat --from `"$packedSample`" --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -ne 0) "save-handoff 未拦截打包提示词内容"

            & cmd.exe /c "save-handoff.bat --from --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -ne 0) "save-handoff 未拦截缺值的 --from 参数"
        } finally {
            Pop-Location
        }
        $afterGuard = [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8)
        Assert-True ($afterGuard -match "KEEP_BEFORE_PACK_GUARD") "拦截失败导致 HANDOFF.md 被破坏"
    }

    # 17. 回归测试：仅有 .handoff.bak 时 rollback-handoff --latest 不覆盖原备份
    Test-Case 17 "回归测试：仅有 .handoff.bak 时回滚先读后备不自毁" {
        $histDir = Join-Path $testRoot ".handoff-history"
        if (Test-Path -LiteralPath $histDir) { Remove-Item -LiteralPath $histDir -Recurse -Force }
        $handoffPath = Join-Path $testRoot "HANDOFF.md"
        $bakPath = Join-Path $testRoot ".handoff.bak"
        [IO.File]::WriteAllText($handoffPath, "# 环境与任务回执 (HANDOFF)`n- **当前总目标**：CURRENT_BROKEN_VER`n", $utf8NoBom)
        [IO.File]::WriteAllText($bakPath, "# 环境与任务回执 (HANDOFF)`n- **当前总目标**：GOOD_BAK_VER`n", $utf8NoBom)

        Push-Location $testRoot
        try {
            & cmd.exe /c "rollback-handoff.bat --latest --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "仅靠 .handoff.bak 回滚失败"
        } finally {
            Pop-Location
        }

        $restoredHandoff = [IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8)
        $swappedBak = [IO.File]::ReadAllText($bakPath, [Text.Encoding]::UTF8)
        Assert-True ($restoredHandoff -match "GOOD_BAK_VER") "rollback-handoff 自我覆盖，未恢复 GOOD_BAK_VER"
        Assert-True ($swappedBak -match "CURRENT_BROKEN_VER") "回滚后 .handoff.bak 未保留回滚前的 CURRENT_BROKEN_VER"
    }

    # 18. 回归测试：非 Git 目录执行 save-handoff --git-commit 优雅降级返回 0
    Test-Case 18 "回归测试：非 Git 目录 --git-commit 优雅跳过不抛异常" {
        $nonGitDir = Join-Path $sandboxDir "non-git 测试"
        New-Item -ItemType Directory -Force -Path $nonGitDir | Out-Null
        Copy-Item (Join-Path $repoRoot "save-handoff.bat") $nonGitDir
        $ngInput = Join-Path $nonGitDir "ng input.txt"
        [IO.File]::WriteAllText($ngInput, "# 环境与任务回执 (HANDOFF)`n- **当前总目标**：NON_GIT_OK`n", $utf8NoBom)

        Push-Location $nonGitDir
        try {
            $ngOut = (& cmd.exe /c "save-handoff.bat --from `"$ngInput`" --git-commit --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0) "非 Git 目录 --git-commit 异常退出 $LASTEXITCODE : $ngOut"
        } finally {
            Pop-Location
        }
        $ngSaved = [IO.File]::ReadAllText((Join-Path $nonGitDir "HANDOFF.md"), [Text.Encoding]::UTF8)
        Assert-True ($ngSaved -match "NON_GIT_OK") "非 Git 目录写回失败"
        Assert-True ($ngOut -match "不是 Git 仓库") "未打印友好的非 Git 仓库跳过提示: $ngOut"
    }

    # 19. 槽位级历史隔离防串槽测试
    Test-Case 19 "模拟槽位级历史隔离，切换槽位后回滚绝不串槽" {
        Push-Location $testRoot
        try {
            & cmd.exe /c "slot.bat use slot-b --no-clip --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "切换到 slot-b 失败"

            $b1 = Join-Path $testRoot "b1.txt"
            $b2 = Join-Path $testRoot "b2.txt"
            [IO.File]::WriteAllText($b1, "# 环境与任务回执 (HANDOFF)`n- **当前总目标**：SLOT_B_V1`n", $utf8NoBom)
            [IO.File]::WriteAllText($b2, "# 环境与任务回执 (HANDOFF)`n- **当前总目标**：SLOT_B_V2`n", $utf8NoBom)

            Start-Sleep -Milliseconds 30
            & cmd.exe /c "save-handoff.bat --from `"$b1`" --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "保存 b1 失败"
            Start-Sleep -Milliseconds 30
            & cmd.exe /c "save-handoff.bat --from `"$b2`" --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "保存 b2 失败"

            & cmd.exe /c "rollback-handoff.bat --latest --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "slot-b 回滚失败"
            $bRestored = [IO.File]::ReadAllText((Join-Path $testRoot "HANDOFF.md"), [Text.Encoding]::UTF8)
            Assert-True ($bRestored -match "SLOT_B_V1") "slot-b 未回滚到自身的 SLOT_B_V1"

            # 切换到空白槽位 slot-c，确认列表与回滚不会串出 default 或 slot-b 的快照
            & cmd.exe /c "slot.bat use slot-c --no-clip --no-pause" | Out-Null
            $cList = (& cmd.exe /c "rollback-handoff.bat --list --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0 -and $cList -match "暂无历史快照") "空白槽位 slot-c 错误读取了其他槽位历史: $cList"

            & cmd.exe /c "rollback-handoff.bat --latest --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -ne 0) "空白槽位 slot-c 不应允许回滚"
        } finally {
            Pop-Location
        }
    }

    # 20. pack-prompt.bat 敏感密钥自动脱敏与 --no-redact 开关测试
    Test-Case 20 "模拟 pack-prompt.bat 敏感密钥自动脱敏与 --no-redact" {
        $srcDir = Join-Path $testRoot "src"
        New-Item -ItemType Directory -Force -Path $srcDir | Out-Null
        # 运行时动态拼接伪造示例密钥，避免源码中出现完整固定模式触发误报
        $fakeGoogleKey = "AIza" + "SyDummyTestKey1234567890123456789012345"
        $fakeGhToken = "ghp_" + "DummyTestToken1234567890123456789012"
        $secretLines = @(
            "const a = '$fakeGoogleKey';",
            "const b = '$fakeGhToken';",
            "const c = 'normal_config_value';"
        )
        [IO.File]::WriteAllText((Join-Path $srcDir "secrets.ts"), ($secretLines -join "`n") + "`n", $utf8NoBom)

        $secHandoff = @'
# 环境与任务回执 (HANDOFF)
- **最后执行端**：Antigravity 桌面端
- **当前总目标**：测试密钥脱敏
- **涉及关键文件**：
  - `src/secrets.ts:1-3` — 含伪造密钥样例
- **下一步要做的事**：核查配置。
'@
        [IO.File]::WriteAllText((Join-Path $testRoot "HANDOFF.md"), ($secHandoff -replace "`r`n", "`n") + "`n", $utf8NoBom)

        $redactedOut = Join-Path $testRoot "packed redacted.txt"
        $rawOut = Join-Path $testRoot "packed raw.txt"
        Push-Location $testRoot
        try {
            $redactStdout = (& cmd.exe /c "pack-prompt.bat --out `"$redactedOut`" --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0) "脱敏打包失败"
            Assert-True ($redactStdout -match "已自动脱敏") "未打印脱敏提示: $redactStdout"

            & cmd.exe /c "pack-prompt.bat --out `"$rawOut`" --no-redact --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "--no-redact 打包失败"
        } finally {
            Pop-Location
        }

        $redactedTxt = [IO.File]::ReadAllText($redactedOut, [Text.Encoding]::UTF8)
        $rawTxt = [IO.File]::ReadAllText($rawOut, [Text.Encoding]::UTF8)
        Assert-True ($redactedTxt -match "\[REDACTED_SECRET\]") "未写入脱敏占位符"
        Assert-True ($redactedTxt -notmatch "SyDummyTestKey") "Google Key 明文未脱敏"
        Assert-True ($redactedTxt -notmatch "DummyTestToken") "GitHub Token 明文未脱敏"
        Assert-True ($redactedTxt -match "normal_config_value") "正常文本被误脱敏"
        Assert-True ($rawTxt -match "SyDummyTestKey" -and $rawTxt -match "DummyTestToken") "--no-redact 未保留明文"
    }

    # 21. 含 & 特殊字符路径参数传递测试（修复 CMD 参数转义）
    Test-Case 21 "模拟含 & 字符路径参数传递无损通过" {
        $ampIn = Join-Path $testRoot "in & out.txt"
        $ampOut = Join-Path $testRoot "packed & result.txt"
        [IO.File]::WriteAllText($ampIn, "# 环境与任务回执 (HANDOFF)`n- **当前总目标**：AMP_PATH_OK`n", $utf8NoBom)

        Push-Location $testRoot
        try {
            & cmd.exe /c "save-handoff.bat --from `"$ampIn`" --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "save-handoff 传含 & 路径失败"

            & cmd.exe /c "pack-prompt.bat --out `"$ampOut`" --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "pack-prompt 传含 & 路径失败"
        } finally {
            Pop-Location
        }

        $ampSaved = [IO.File]::ReadAllText((Join-Path $testRoot "HANDOFF.md"), [Text.Encoding]::UTF8)
        $ampPacked = [IO.File]::ReadAllText($ampOut, [Text.Encoding]::UTF8)
        Assert-True ($ampSaved -match "AMP_PATH_OK") "含 & 输入路径未能写入 HANDOFF.md"
        Assert-True ($ampPacked -match "AMP_PATH_OK") "含 & 输出路径未生成有效打包结果"
    }

    # 22. relay.bat status 总控与上下文水位看板校验
    Test-Case 22 "模拟 relay.bat status 本地上下文水位看板" {
        Push-Location $testRoot
        try {
            $dashOut = (& cmd.exe /c "relay.bat status --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0) "relay.bat status 失败: $dashOut"
        } finally {
            Pop-Location
        }
        Assert-True ($dashOut -match "HANDOFF\.md" -and $dashOut -match "tokens" -and $dashOut -match "打包水位") "看板输出缺少核心水位信息: $dashOut"
        Assert-True ($dashOut -match "当前槽位\s*:\s*\[slot-c\]") "看板未正确识别当前槽位 slot-c: $dashOut"
    }

    # 23. 跨槽位回执与 .handoff.bak 彻底防串槽测试
    Test-Case 23 "模拟跨槽位回执拦截与切槽回滚彻底防串槽" {
        $isoSlotRoot = Join-Path $sandboxDir "iso-slot-test"
        New-Item -ItemType Directory -Force -Path $isoSlotRoot | Out-Null
        foreach ($bat in @("init-dual-relay.bat", "save-handoff.bat", "slot.bat", "rollback-handoff.bat")) {
            Copy-Item (Join-Path $repoRoot $bat) $isoSlotRoot
        }

        Push-Location $isoSlotRoot
        try {
            & cmd.exe /c "init-dual-relay.bat --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "初始化失败"

            # 此时 default 槽位没有任何历史快照
            & cmd.exe /c "slot.bat use slot-b --no-clip --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "切到 slot-b 失败"

            $bWrite = Join-Path $isoSlotRoot "b-write.txt"
            [IO.File]::WriteAllText($bWrite, "# 环境与任务回执 (HANDOFF)`n- **目标槽位**：slot-b`n- **当前总目标**：SLOT_B_ONLY`n", $utf8NoBom)
            & cmd.exe /c "save-handoff.bat --from `"$bWrite`" --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "slot-b 写回失败"

            # 模拟迟到的 slot-a 回执试图写入 slot-b（应被拦截）
            $lateA = Join-Path $isoSlotRoot "late-a.txt"
            [IO.File]::WriteAllText($lateA, "# 环境与任务回执 (HANDOFF)`n- **目标槽位**：slot-a`n- **当前总目标**：LATE_FROM_A`n", $utf8NoBom)
            & cmd.exe /c "save-handoff.bat --from `"$lateA`" --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -ne 0) "迟到的 slot-a 回执未被拦截"
            $stillB = [IO.File]::ReadAllText((Join-Path $isoSlotRoot "HANDOFF.md"), [Text.Encoding]::UTF8)
            Assert-True ($stillB -match "SLOT_B_ONLY") "拦截失败导致 slot-b 被破坏"

            # 切回 default（default 从未写回过），尝试 --latest 绝不能恢复出 slot-b 的旧备份
            & cmd.exe /c "slot.bat use default --no-clip --no-pause" | Out-Null
            & cmd.exe /c "rollback-handoff.bat --latest --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -ne 0) "default 无历史时不应错误回滚出 slot-b 的全局备份"
        } finally {
            Pop-Location
        }
    }

    # 24. 紧贴中文 Token 脱敏 + github_pat_ + 看板水位与实包一致校验
    Test-Case 24 "模拟紧贴中文脱敏与看板水位和实包字符数一致" {
        $srcDir = Join-Path $testRoot "src"
        $tightGh = "ghp_" + "TightChineseToken1234567890123456789"
        $tightPat = "github_pat_" + "11ABCDEFG0123456789_AbCdEfGhIjKlMnOpQrSt"
        [IO.File]::WriteAllText((Join-Path $srcDir "tight.ts"), "配置密钥：${tightGh}完毕`n备用：${tightPat}结束`n", $utf8NoBom)

        $tightHandoff = @'
# 环境与任务回执 (HANDOFF)
- **最后执行端**：Antigravity 桌面端
- **目标槽位**：slot-c
- **当前总目标**：验证水位一致与紧贴中文脱敏
- **涉及关键文件**：
  - `src/tight.ts:1-2` — 密钥样本
- **下一步要做的事**：核对脱敏。
'@
        [IO.File]::WriteAllText((Join-Path $testRoot "HANDOFF.md"), ($tightHandoff -replace "`r`n", "`n") + "`n", $utf8NoBom)

        $tightOut = Join-Path $testRoot "packed tight.txt"
        Push-Location $testRoot
        try {
            & cmd.exe /c "pack-prompt.bat --out `"$tightOut`" --no-pause" | Out-Null
            Assert-True ($LASTEXITCODE -eq 0) "pack-prompt tight 失败"
            $dashTight = (& cmd.exe /c "relay.bat status --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0) "relay.bat status 失败"
        } finally {
            Pop-Location
        }

        $tightTxt = [IO.File]::ReadAllText($tightOut, [Text.Encoding]::UTF8)
        Assert-True ($tightTxt -notmatch "TightChineseToken" -and $tightTxt -notmatch "11ABCDEFG0123456789") "紧贴中文的 GitHub Token 未脱敏"
        $actualChars = $tightTxt.Length
        Assert-True ($dashTight -match "\($actualChars / 24000 字符") "看板字符数与实包 $actualChars 不一致: $dashTight"
    }

    # 25. Windows Junction 重解析点路径穿越真实拦截测试
    Test-Case 25 "模拟 Windows 目录 Junction 重解析点越界读取拦截" {
        $outsideVault = Join-Path $sandboxDir "outside-vault"
        New-Item -ItemType Directory -Force -Path $outsideVault | Out-Null
        [IO.File]::WriteAllText((Join-Path $outsideVault "vault.md"), "VAULT_SECRET_DATA`n", $utf8NoBom)

        $juncLink = Join-Path $testRoot "outputs\linked-vault"
        & cmd.exe /c "mklink /J `"$juncLink`" `"$outsideVault`"" | Out-Null
        Assert-True ($LASTEXITCODE -eq 0) "创建测试用目录 Junction 失败"

        $juncHandoff = @'
# 环境与任务回执 (HANDOFF)
- **最后执行端**：Antigravity 桌面端
- **目标槽位**：slot-c
- **当前总目标**：测试 Junction 拦截
- **已完成事项**：
  - [x] 引用 `outputs/linked-vault/vault.md`
- **涉及关键文件**：
  - `outputs/linked-vault/vault.md:1-1` — 重解析点诱饵
- **下一步要做的事**：确认被拦截。
'@
        [IO.File]::WriteAllText((Join-Path $testRoot "HANDOFF.md"), ($juncHandoff -replace "`r`n", "`n") + "`n", $utf8NoBom)

        $juncOut = Join-Path $testRoot "packed junc.txt"
        Push-Location $testRoot
        try {
            $juncStdout = (& cmd.exe /c "pack-prompt.bat --out `"$juncOut`" --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0) "pack-prompt junction 执行异常"
            $dashJunc = (& cmd.exe /c "relay.bat status --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0) "relay.bat status junction 执行异常"
        } finally {
            Pop-Location
            if (Test-Path -LiteralPath $juncLink) {
                & cmd.exe /c "rmdir `"$juncLink`"" | Out-Null
            }
        }

        $juncPacked = [IO.File]::ReadAllText($juncOut, [Text.Encoding]::UTF8)
        Assert-True ($juncPacked -notmatch "VAULT_SECRET_DATA") "Junction 重解析点防护失效，泄露了外部文件"
        Assert-True ($juncStdout -match "已拦截" -and $dashJunc -match "拦截") "未报告拦截 Junction 统计"
    }

    Write-Host ""
    Write-Host "[ALL 25 SIMULATION TESTS PASSED]" -ForegroundColor Green
    exit 0
}
finally {
    if ($null -ne $oldClip) {
        try { Set-Clipboard -Value $oldClip } catch {}
    }
    if (Test-Path -LiteralPath $sandboxDir) {
        Remove-Item -LiteralPath $sandboxDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
