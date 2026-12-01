$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$repoRoot = Split-Path -Parent $PSScriptRoot
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$testRoot = Join-Path $env:TEMP ("dual relay 测试空间 " + [guid]::NewGuid().ToString("N").Substring(0, 8))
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
    Write-Host "[$Index/12] $Name ..." -NoNewline
    & $Body
    Write-Host " PASS" -ForegroundColor Green
}

try {
    # 1. 仓库编码、行尾与语法防踩坑检查
    Test-Case 1 "仓库编码、CRLF 批处理行尾与引号安全体检" {
        $batFiles = @(
            "init-dual-relay.bat",
            "save-handoff.bat",
            "watch-handoff.bat",
            "pack-prompt.bat",
            "slot.bat",
            "rollback-handoff.bat"
        )
        foreach ($bat in $batFiles) {
            $p = Join-Path $repoRoot $bat
            Assert-True (Test-Path -LiteralPath $p) "缺少脚本文件: $bat"
            Assert-True (-not (Has-Utf8Bom $p)) "$bat 不应包含 UTF-8 BOM"
            $raw = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)
            Assert-True ($raw.Contains("`r`n")) "$bat 必须使用 CRLF 行尾"
            $strippedCrlf = $raw.Replace("`r`n", "")
            Assert-True (-not $strippedCrlf.Contains("`n")) "$bat 不应混用单独的 LF 行尾"

            # 检查 ###PS_BEGIN### 后的双引号语句中未混入中文弯引号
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

    # 准备含空格与中文的临时测试目录
    New-Item -ItemType Directory -Force -Path $testRoot | Out-Null
    foreach ($bat in @("init-dual-relay.bat", "save-handoff.bat", "watch-handoff.bat", "pack-prompt.bat", "slot.bat", "rollback-handoff.bat")) {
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
            & cmd.exe /c "init-dual-relay.bat --force --no-pause" | Out-Null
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

        $aHandoff = @"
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
"@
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
        $validText = @"
``````markdown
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
``````
"@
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
        $longLines = @("# 环境与任务回执 (HANDOFF)") + (1..84 | ForEach-Object { "- 冗余条目 $_" })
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

        $watchValid = @"
``````markdown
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
``````
"@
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

        $packHandoff = @"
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
"@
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

    # 11. 模拟多版本历史快照与 rollback-handoff.bat 回滚
    Test-Case 11 "模拟 .handoff-history/ 历史快照与 rollback-handoff.bat 回滚" {
        $histDir = Join-Path $testRoot ".handoff-history"
        if (Test-Path -LiteralPath $histDir) {
            Remove-Item -LiteralPath $histDir -Recurse -Force
        }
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

        Assert-True (Test-Path -LiteralPath $histDir) "未创建 .handoff-history 目录"
        $histFiles = @(Get-ChildItem -LiteralPath $histDir -Filter "*-HANDOFF.md")
        Assert-True ($histFiles.Count -eq 3) "历史快照数量预期为 3，实际为 $($histFiles.Count)"

        Push-Location $testRoot
        try {
            $rbList = (& cmd.exe /c "rollback-handoff.bat --list --no-pause" 2>&1 | Out-String)
            Assert-True ($LASTEXITCODE -eq 0 -and $rbList -match "REV_2") "rollback-handoff.bat --list 输出异常"

            # 按降序: [1]=REV_2, [2]=REV_1, [3]=REV_0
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

            # 制造未暂存改动与已暂存改动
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

    Write-Host ""
    Write-Host "[ALL 12 SIMULATION TESTS PASSED]" -ForegroundColor Green
    exit 0
}
finally {
    if ($null -ne $oldClip) {
        try { Set-Clipboard -Value $oldClip } catch {}
    }
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
