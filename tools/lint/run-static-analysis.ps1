<#
.SYNOPSIS
  外部の静的解析（cppcheck など）を実行し、変更した行の警告だけを報告する。

.DESCRIPTION
  ツールは lint/static-analysis.json で設定する。既存コードの警告は報告しない（変更した行だけを見る）。
  変更が原因でも、変更していない行に出る警告（呼び出し側への影響など）は見逃すので、レビュー観点で補う。

  対象範囲は run-lint.ps1 と同じ（Files / Changed / Staged / Range / Branch / BeforeAfter）。
  01_変更前 は既存システムのコピーなので、常に対象外。
  02_変更後 には対象のファイルしかないため、include が見つからないなどの警告は出てもよい（変更した行の警告だけを見る）。
  新しく追加したファイルは、すべての行が対象になる。

  設定の各ツール
    name     : 表示名
    enabled  : false なら使わない
    lang     : cpp / csharp（カンマ区切りで複数可）。対象ファイルの拡張子を決める
    command  : 実行するコマンド。{file}（対象ファイルのフルパス）、{root}（リポジトリのルート）を置き換える
    perFile  : true なら対象ファイルごとに command を実行する。false なら1回だけ
    pattern  : 出力の1行を読む正規表現。名前付きグループ file、line、severity、message、rule（rule は任意）
    required : true なら、ツールがないときにエラーにする（既定は注意を出して飛ばす）
  failOn は error（エラーだけ不合格）か warning（警告も不合格）。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint/run-static-analysis.ps1 -Scope Branch -BaseRef release/P-2026-07
#>
param(
    [ValidateSet('Files', 'Changed', 'Staged', 'Range', 'Branch', 'BeforeAfter')][string]$Scope = 'Changed',
    [string[]]$Files = @(),
    [string]$BaseRef,
    [string]$Root,
    [string]$ConfigFile,
    [switch]$AsJson
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }
if (-not $ConfigFile) { $ConfigFile = Join-Path $Root 'lint/static-analysis.json' }

if (-not (Test-Path -LiteralPath $ConfigFile)) {
    Write-Output "静的解析の設定（$ConfigFile）がないため、飛ばします。"
    exit 0
}
$config = (Read-Utf8File $ConfigFile) | ConvertFrom-Json
$failOn = $(if ($config.failOn) { $config.failOn } else { 'warning' })
$tools = @($config.tools | Where-Object { $_.enabled -ne $false })
if ($tools.Count -eq 0) { Write-Output '有効な静的解析ツールがありません。'; exit 0 }
if (($Scope -eq 'Range' -or $Scope -eq 'Branch') -and -not $BaseRef) { Write-Output "エラー: -Scope $Scope には -BaseRef が必要です"; exit 1 }

# ---------------------------------------------------------------- 対象ファイルと追加行
$targets = @{}   # キー：パスキー、値：@{ RepoPath; FullPath; Added }
function Add-Target {
    param([string]$RepoPath, $Added)
    if ((Get-PathKey $RepoPath).StartsWith((Get-PathKey ((Get-BeforeDir) + '/')))) { return }
    $full = Join-Path $Root $RepoPath
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { return }
    $lim = Limit-ToBeforeAfter -Root $Root -RepoPath $RepoPath -Added $Added
    if ($lim.Skip) { return }
    $Added = $lim.Added
    $script:targets[(Get-PathKey $RepoPath)] = [pscustomobject]@{ RepoPath = $RepoPath; FullPath = [System.IO.Path]::GetFullPath($full); Added = $Added }
}
if ($Scope -eq 'Files') {
    foreach ($f in $Files) {
        $rp = ConvertTo-RepoPath $f $Root
        if (-not $rp) { continue }
        & git -C $Root ls-files --error-unmatch -- $rp 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { Add-Target $rp $null } else { Add-Target $rp (Get-AddedLines -Root $Root -RepoPath $rp) }
    }
} else {
    $ct = Get-ChangedTargets -Root $Root -Scope $Scope -BaseRef $BaseRef
    foreach ($rp in $ct.Keys) { Add-Target $rp $ct[$rp] }
}

$langExt = @{ cpp = @('.c', '.cc', '.cpp', '.cxx', '.h', '.hh', '.hpp', '.hxx'); csharp = @('.cs') }

# ---------------------------------------------------------------- 実行
$found = @()
$failedTools = @()
foreach ($tool in $tools) {
    $exts = @()
    foreach ($lg in ([string]$tool.lang -split ',')) { if ($langExt[$lg.Trim()]) { $exts += $langExt[$lg.Trim()] } }
    $toolFiles = @($targets.Values | Where-Object { $exts -contains [System.IO.Path]::GetExtension($_.RepoPath).ToLowerInvariant() })
    if ($toolFiles.Count -eq 0) { continue }

    $outputs = @()
    if ($true) {
        $commands = @()
        if ($tool.perFile) { foreach ($f in $toolFiles) { $commands += ($tool.command -replace '\{file\}', ('"' + $f.FullPath + '"') -replace '\{root\}', ('"' + $Root + '"')) } }
        else { $commands += ($tool.command -replace '\{root\}', ('"' + $Root + '"')) }
        $missing = $false
        foreach ($cmd in $commands) {
            $res = Invoke-CommandLine -Command $cmd -WorkDir $Root
            if ($null -eq $res) { $missing = $true; break }
            $outputs += ,$res.Lines
        }
        if ($missing) {
            if ($tool.required) { $failedTools += $tool.name; Write-Output "エラー: $($tool.name) を実行できません" }
            else { Write-Output "注意: $($tool.name) を実行できないため飛ばします" }
            continue
        }
    }
    foreach ($lines in $outputs) {
        foreach ($line in $lines) {
            $m = [regex]::Match($line, $tool.pattern)
            if (-not $m.Success) { continue }
            $rp = ConvertTo-RepoPath ($m.Groups['file'].Value.Trim()) $Root
            if (-not $rp) { continue }
            $t = $targets[(Get-PathKey $rp)]
            if (-not $t) { continue }
            $lineNo = [int]$m.Groups['line'].Value
            if ($null -ne $t.Added -and -not $t.Added.ContainsKey($lineNo)) { continue }
            $sev = $m.Groups['severity'].Value.ToLowerInvariant()
            $level = $(if ($sev -eq 'error' -or $sev -eq 'fatal') { 'error' } else { 'warning' })
            $found += [pscustomobject]@{
                Tool = $tool.name; Path = $t.RepoPath; Line = $lineNo; Severity = $level
                Rule = $(if ($m.Groups['rule'].Success) { $m.Groups['rule'].Value } else { '' })
                Message = $m.Groups['message'].Value.Trim()
            }
        }
    }
}
$found = @($found | Sort-Object Path, Line, Tool, Rule, Message -Unique)
$failing = @($found | Where-Object { $failOn -eq 'warning' -or $_.Severity -eq 'error' })

if ($AsJson) {
    [pscustomobject]@{
        ok       = ($failing.Count -eq 0 -and $failedTools.Count -eq 0)
        files    = $targets.Count
        findings = @($found | ForEach-Object { [pscustomobject]@{ tool = $_.Tool; path = $_.Path; line = $_.Line; severity = $_.Severity; rule = $_.Rule; message = $_.Message } })
    } | ConvertTo-Json -Depth 4
} else {
    foreach ($f in $found) { Write-Output ("{0}:{1}: [{2}{3}] {4}（{5}）" -f $f.Path, $f.Line, $f.Tool, $(if ($f.Rule) { ' ' + $f.Rule } else { '' }), $f.Message, $f.Severity) }
    Write-Output ("静的解析：{0} ファイル、変更した行の警告 {1} 件" -f $targets.Count, $found.Count)
}
if ($failing.Count -gt 0 -or $failedTools.Count -gt 0) { exit 1 }
exit 0
