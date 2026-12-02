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

$outFile = $null
$noClip = $false
$noRedact = $false
$previewMode = $false
$budget = 24000
for ($i = 0; $i -lt $tokens.Count; $i++) {
    if ($tokens[$i] -eq "--out") {
        if (($i + 1) -ge $tokens.Count -or $tokens[$i + 1] -match '^--') {
            Write-Host "[错误] --out 参数缺少输出文件路径。" -ForegroundColor Red
            exit 1
        }
        $outFile = $tokens[$i + 1]
        $i++
    } elseif ($tokens[$i] -eq "--budget") {
        $parsedBudget = 0
        if (($i + 1) -ge $tokens.Count -or -not [int]::TryParse($tokens[$i + 1], [ref]$parsedBudget) -or $parsedBudget -lt 1) {
            Write-Host "[错误] --budget 参数必须为正整数。" -ForegroundColor Red
            exit 1
        }
        $budget = $parsedBudget
        $i++
    } elseif ($tokens[$i] -eq "--no-clip") {
        $noClip = $true
    } elseif ($tokens[$i] -eq "--no-redact") {
        $noRedact = $true
    } elseif ($tokens[$i] -eq "--preview") {
        $previewMode = $true
    }
}

$geminiPath = Join-Path $baseDir "GEMINI.md"
$handoffPath = Join-Path $baseDir "HANDOFF.md"

if (-not (Test-Path -LiteralPath $geminiPath) -or -not (Test-Path -LiteralPath $handoffPath)) {
    Write-Host "[错误] 未找到 GEMINI.md 或 HANDOFF.md，请先运行 init-dual-relay.bat 初始化底座。" -ForegroundColor Red
    exit 1
}

function Test-NoReparsePointUnderBase {
    param([string]$CandidateFull, [string]$BaseFull)
    if (-not $CandidateFull.StartsWith($BaseFull, [StringComparison]::OrdinalIgnoreCase)) {
        return $false
    }
    $curr = $CandidateFull.TrimEnd('\')
    $baseClean = $BaseFull.TrimEnd('\')
    while ($curr.Length -gt $baseClean.Length) {
        if (Test-Path -LiteralPath $curr) {
            try {
                $item = Get-Item -LiteralPath $curr -Force -ErrorAction Stop
                if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    return $false
                }
            } catch {
                return $false
            }
        }
        $parent = Split-Path -Parent $curr
        if (-not $parent -or $parent -eq $curr) { break }
        $curr = $parent.TrimEnd('\')
    }
    return $true
}

function Read-StreamSlice {
    param(
        [string]$FilePath,
        [int]$StartLine,
        [int]$MaxLines
    )
    $collected = New-Object System.Collections.Generic.List[string]
    $hasMore = $false
    $currentNo = 0
    $maxSingleLine = 4000
    $reader = New-Object System.IO.StreamReader($FilePath, [Text.Encoding]::UTF8, $true)
    try {
        while (-not $reader.EndOfStream) {
            $line = $reader.ReadLine()
            $currentNo++
            if ($currentNo -lt $StartLine) { continue }
            if ($collected.Count -lt $MaxLines) {
                if ($null -ne $line -and $line.Length -gt $maxSingleLine) {
                    $line = $line.Substring(0, $maxSingleLine) + "...[单行过长已截断]"
                }
                $collected.Add($line)
            } else {
                $hasMore = $true
                break
            }
        }
    } finally {
        $reader.Dispose()
    }
    return [PSCustomObject]@{
        Lines = $collected
        HasMore = $hasMore
        LastCollectedLine = ($StartLine + $collected.Count - 1)
    }
}

$baseFull = ([IO.Path]::GetFullPath($baseDir)).TrimEnd('\') + '\'
if (-not (Test-NoReparsePointUnderBase -CandidateFull $geminiPath -BaseFull $baseFull) -or
    -not (Test-NoReparsePointUnderBase -CandidateFull $handoffPath -BaseFull $baseFull)) {
    Write-Host "[安全] 根目录 GEMINI.md 或 HANDOFF.md 为重解析点/符号链接，已拒绝读取。" -ForegroundColor Red
    exit 1
}

$geminiText = ([IO.File]::ReadAllText($geminiPath, [Text.Encoding]::UTF8) -replace "`r`n", "`n").Trim()
$handoffText = ([IO.File]::ReadAllText($handoffPath, [Text.Encoding]::UTF8) -replace "`r`n", "`n").Trim()

$blockedPaths = 0

# 1. 提取 HANDOFF.md 中引用的 outputs/*.md 文件（兼容空格、中文与大小写，禁止 .. 穿越与重解析点）
$refSet = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
foreach ($m in [regex]::Matches($handoffText, '(?i)outputs[/\\]([^\r\n`*?"<>|]+?\.md)(?=[`\s\)\],，。；;]|$)')) {
    $sub = ($m.Groups[1].Value.Trim() -replace '\\', '/')
    $rel = "outputs/" + $sub
    if ($rel -match '\.\.') {
        $blockedPaths++
        continue
    }
    [void]$refSet.Add($rel)
}

# 2. 提取反引号内的精确行号代码切片 `path/to/file.ext:Start-End`
$sliceKeys = New-Object System.Collections.Generic.HashSet[string]
$sliceList = New-Object System.Collections.Generic.List[object]
foreach ($m in [regex]::Matches($handoffText, '`([^`\r\n:]+):(\d+)-(\d+)`')) {
    $relRaw = $m.Groups[1].Value.Trim()
    $startLine = 0
    $endLine = 0
    if (-not [int]::TryParse($m.Groups[2].Value, [ref]$startLine) -or -not [int]::TryParse($m.Groups[3].Value, [ref]$endLine)) {
        continue
    }

    if ($relRaw -match '://' -or $relRaw -match '^\s*[/\\]' -or $relRaw -match '^[A-Za-z]:' -or $relRaw -match '\.\.') {
        $blockedPaths++
        continue
    }

    $winRel = ($relRaw -replace '/', '\').TrimStart('\')
    $candidateFull = [IO.Path]::GetFullPath((Join-Path $baseFull $winRel))
    if (-not (Test-NoReparsePointUnderBase -CandidateFull $candidateFull -BaseFull $baseFull)) {
        $blockedPaths++
        continue
    }

    if ($startLine -lt 1 -or $endLine -lt $startLine) { continue }
    if (-not (Test-Path -LiteralPath $candidateFull -PathType Leaf)) { continue }

    $key = "$($relRaw -replace '\\', '/'):$startLine-$endLine"
    if ($sliceKeys.Add($key)) {
        $sliceList.Add([PSCustomObject]@{
            RelDisplay = ($relRaw -replace '\\', '/')
            FullPath = $candidateFull
            StartLine = $startLine
            EndLine = $endLine
        })
    }
}

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine("我正在进行双端工作接力（当前无需挂载 Google Drive，所有上下文已按需打包如下）。")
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
    $fullRef = [IO.Path]::GetFullPath((Join-Path $baseFull $winRel))
    if (-not (Test-NoReparsePointUnderBase -CandidateFull $fullRef -BaseFull $baseFull)) {
        $blockedPaths++
        continue
    }
    if (Test-Path -LiteralPath $fullRef -PathType Leaf) {
        $streamRes = Read-StreamSlice -FilePath $fullRef -StartLine 1 -MaxLines 300
        [void]$sb.AppendLine("")
        [void]$sb.AppendLine("================ $rel ================")
        if (-not $streamRes.HasMore) {
            $joinedRef = ($streamRes.Lines -join "`n").TrimEnd()
            [void]$sb.AppendLine($joinedRef)
            $inlinedCount++
        } else {
            [void]$sb.AppendLine("[文件 $rel 超过 300 行自动内联上限，已流式跳过，请按需手动上传该文件]")
            $skippedCount++
        }
    }
}

$sliceCount = 0
foreach ($sl in $sliceList) {
    $reqCount = $sl.EndLine - $sl.StartLine + 1
    $capped = ($reqCount -gt 200)
    $maxFetch = if ($capped) { 200 } else { $reqCount }
    $sliceRes = Read-StreamSlice -FilePath $sl.FullPath -StartLine $sl.StartLine -MaxLines $maxFetch
    if ($sliceRes.Lines.Count -eq 0) { continue }

    $actualEnd = $sliceRes.LastCollectedLine
    $truncatedNote = if ($capped -and $sliceRes.Lines.Count -eq 200) { "（已按单切片 200 行上限截断）" } else { "" }
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("================ 代码切片: $($sl.RelDisplay) (L$($sl.StartLine)-L$actualEnd)$truncatedNote ================")
    for ($idx = 0; $idx -lt $sliceRes.Lines.Count; $idx++) {
        $ln = $sl.StartLine + $idx
        [void]$sb.AppendLine(("{0,4} | {1}" -f $ln, $sliceRes.Lines[$idx]))
    }
    $sliceCount++
}

$packed = ($sb.ToString() -replace "`r`n", "`n").TrimEnd() + "`n"

# 本地敏感信息自动脱敏扫描（紧贴中文也生效，支持 github_pat_ 与同类型 PEM 防回溯）
$script:redactCount = 0
if (-not $noRedact) {
    $secretPatterns = @(
        '-----BEGIN ([A-Z0-9 ]*PRIVATE KEY)-----[\s\S]{1,8192}?-----END \1-----',
        '(?<![A-Za-z0-9_\-])AIza[0-9A-Za-z\-_]{35,}(?![A-Za-z0-9_\-])',
        '(?<![A-Za-z0-9_\-])sk-(?:proj-|svcacct-)?[A-Za-z0-9\-_]{20,}(?![A-Za-z0-9_\-])',
        '(?<![A-Za-z0-9_])(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})(?![A-Za-z0-9_])',
        '(?<![A-Za-z0-9_])AKIA[0-9A-Z]{16}(?![A-Za-z0-9_])'
    )
    foreach ($sp in $secretPatterns) {
        $packed = [regex]::Replace($packed, $sp, {
            param($m)
            $script:redactCount++
            return "[REDACTED_SECRET]"
        })
    }
}

$nonAsciiCount = ([regex]::Matches($packed, '[^\x00-\x7F]')).Count
$asciiCount = $packed.Length - $nonAsciiCount
$estTokens = [int][Math]::Ceiling($nonAsciiCount * 1.2 + $asciiCount / 4.0)

if ($previewMode) {
    Write-Output "PREVIEW_STATS|chars=$($packed.Length)|tokens=$estTokens|inlined=$inlinedCount|slices=$sliceCount|skipped=$skippedCount|redacted=$script:redactCount|blocked=$blockedPaths"
    exit 0
}

$redactLabel = if ($noRedact) { "脱敏关闭" } else { "脱敏 $script:redactCount 处" }

if ($outFile) {
    $outParent = Split-Path -Parent $outFile
    if ($outParent -and -not (Test-Path -LiteralPath $outParent)) {
        New-Item -ItemType Directory -Force -Path $outParent | Out-Null
    }
    [IO.File]::WriteAllText($outFile, $packed, $utf8NoBom)
    Write-Host "[成功] 已将接力提示词打包写入: $outFile" -ForegroundColor Green
    Write-Host "       统计: $($packed.Length) 字符 | 粗略估算约 $estTokens tokens | 内联产出 $inlinedCount 个 | 代码切片 $sliceCount 处 | 跳过大文件 $skippedCount 个 | $redactLabel" -ForegroundColor DarkGray
    if ($script:redactCount -gt 0) {
        Write-Host "[安全] 检测到 $script:redactCount 处疑似密钥/私钥，已自动脱敏为 [REDACTED_SECRET]（如需明文可加 --no-redact）。" -ForegroundColor Yellow
    }
    if ($blockedPaths -gt 0) {
        Write-Host "[安全] 已拦截 $blockedPaths 个越界、重解析点或绝对路径引用。" -ForegroundColor Yellow
    }
    if ($packed.Length -gt $budget) {
        Write-Host "[提示] 当前打包共 $($packed.Length) 字符（粗略估算约 $estTokens tokens），已超过预设预算 $budget 字符，建议缩小代码切片范围或把长文移到 outputs/。" -ForegroundColor Yellow
    }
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
    Write-Host "[成功] 已将完整接力上下文复制到剪贴板！" -ForegroundColor Green
    Write-Host "       统计: $($packed.Length) 字符 | 粗略估算约 $estTokens tokens | 内联产出 $inlinedCount 个 | 代码切片 $sliceCount 处 | 跳过大文件 $skippedCount 个 | $redactLabel" -ForegroundColor DarkGray
    Write-Host "       现在可直接打开 Gemini 桌面端（Alt + Space）或网页版，Ctrl + V 粘贴发送即可。" -ForegroundColor Yellow
} elseif ($noClip) {
    Write-Host "[完成] 已打包上下文（$($packed.Length) 字符 | 粗略估算约 $estTokens tokens | 内联 $inlinedCount | 切片 $sliceCount | 跳过 $skippedCount | $redactLabel），按 --no-clip 未写入剪贴板。" -ForegroundColor Cyan
} else {
    Write-Host "[提示] 未能写入剪贴板，请使用 --out 参数输出到文件后手动复制。" -ForegroundColor Yellow
}

if ($script:redactCount -gt 0) {
    Write-Host "[安全] 检测到 $script:redactCount 处疑似密钥/私钥，已自动脱敏为 [REDACTED_SECRET]（如需明文可加 --no-redact）。" -ForegroundColor Yellow
}
if ($blockedPaths -gt 0) {
    Write-Host "[安全] 已拦截 $blockedPaths 个越界、重解析点或绝对路径引用。" -ForegroundColor Yellow
}
if ($packed.Length -gt $budget) {
    Write-Host "[提示] 当前打包共 $($packed.Length) 字符（粗略估算约 $estTokens tokens），已超过预设预算 $budget 字符，建议缩小代码切片范围或把长文移到 outputs/。" -ForegroundColor Yellow
}
exit 0
