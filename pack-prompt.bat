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

$outFile = $null
$noClip = $false
for ($i = 0; $i -lt $tokens.Count; $i++) {
    if ($tokens[$i] -eq "--out" -and ($i + 1) -lt $tokens.Count) {
        $outFile = $tokens[$i + 1]
        $i++
    } elseif ($tokens[$i] -eq "--no-clip") {
        $noClip = $true
    }
}

$geminiPath = Join-Path $baseDir "GEMINI.md"
$handoffPath = Join-Path $baseDir "HANDOFF.md"

if (-not (Test-Path -LiteralPath $geminiPath) -or -not (Test-Path -LiteralPath $handoffPath)) {
    Write-Host "[错误] 未找到 GEMINI.md 或 HANDOFF.md，请先运行 init-dual-relay.bat 初始化底座。" -ForegroundColor Red
    exit 1
}

$geminiText = ([IO.File]::ReadAllText($geminiPath, [Text.Encoding]::UTF8) -replace "`r`n", "`n").Trim()
$handoffText = ([IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8) -replace "`r`n", "`n").Trim()

# 提取 HANDOFF.md 中引用的 outputs/*.md 文件（禁止 .. 穿越）
$refSet = New-Object System.Collections.Generic.HashSet[string]
foreach ($m in [regex]::Matches($handoffText, 'outputs/([A-Za-z0-9_\-\.\u4e00-\u9fa5/]+\.md)')) {
    $rel = "outputs/" + $m.Groups[1].Value
    if ($rel -notmatch '\.\.') {
        [void]$refSet.Add($rel)
    }
}

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine("我正在进行双端工作接力（当前无需挂载 Google Drive，所有上下文已完整打包如下）。")
[void]$sb.AppendLine("请严格遵守下方的 GEMINI.md 协议，从 HANDOFF.md 的 [下一步要做的事] 继续推进。")
[void]$sb.AppendLine("本轮工作结束时，请在回复最末尾输出更新后的完整 HANDOFF.md Markdown 代码块，方便我写回本地。")
[void]$sb.AppendLine("")
[void]$sb.AppendLine("================ GEMINI.md ================")
[void]$sb.AppendLine($geminiText)
[void]$sb.AppendLine("")
[void]$sb.AppendLine("================ HANDOFF.md ================")
[void]$sb.AppendLine($handoffText)

$inlinedCount = 0
$skippedCount = 0
foreach ($rel in $refSet) {
    $winRel = $rel -replace '/', '\'
    $fullRef = Join-Path $baseDir $winRel
    if (Test-Path -LiteralPath $fullRef) {
        $refRaw = ([IO.File]::ReadAllText($fullRef, [Text.Encoding]::UTF8) -replace "`r`n", "`n").TrimEnd()
        $refLines = ($refRaw -split "`n").Count
        [void]$sb.AppendLine("")
        [void]$sb.AppendLine("================ $rel ================")
        if ($refLines -le 300) {
            [void]$sb.AppendLine($refRaw)
            $inlinedCount++
        } else {
            [void]$sb.AppendLine("[文件 $rel 共 $refLines 行，超过 300 行自动内联上限，请按需手动上传该文件]")
            $skippedCount++
        }
    }
}

$packed = ($sb.ToString() -replace "`r`n", "`n").TrimEnd() + "`n"

if ($outFile) {
    $outParent = Split-Path -Parent $outFile
    if ($outParent -and -not (Test-Path -LiteralPath $outParent)) {
        New-Item -ItemType Directory -Force -Path $outParent | Out-Null
    }
    [IO.File]::WriteAllText($outFile, $packed, $utf8NoBom)
    Write-Host "[成功] 已将接力提示词打包写入: $outFile（内联 $inlinedCount 个引用文件，跳过大文件 $skippedCount 个）。" -ForegroundColor Green
    exit 0
}

$clipOk = $false
if (-not $noClip) {
    for ($tryIdx = 0; $tryIdx -lt 2 -and -not $clipOk; $tryIdx++) {
        try {
            Set-Clipboard -Value $packed
            $clipOk = $true
        } catch {
            Start-Sleep -Milliseconds 150
        }
    }
}

if ($clipOk) {
    Write-Host "[成功] 已将完整接力上下文复制到剪贴板！（共 $($packed.Length) 字符，内联 $inlinedCount 个引用文件，跳过大文件 $skippedCount 个）" -ForegroundColor Green
    Write-Host "       现在可直接打开 Gemini 桌面端（Alt + Space）或网页版，Ctrl + V 粘贴发送即可。" -ForegroundColor Yellow
} elseif ($noClip) {
    Write-Host "[完成] 已打包上下文（共 $($packed.Length) 字符，内联 $inlinedCount 个引用文件，跳过大文件 $skippedCount 个），按 --no-clip 未写入剪贴板。" -ForegroundColor Cyan
} else {
    Write-Host "[提示] 未能写入剪贴板，请使用 --out 参数输出到文件后手动复制。" -ForegroundColor Yellow
}
exit 0
