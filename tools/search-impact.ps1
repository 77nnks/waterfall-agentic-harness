<#
.SYNOPSIS
  過去の案件の影響調査の記録（汎用ナレッジの impact/）と、チームの地図（team/scope.json、team/features.md）を検索する。

.DESCRIPTION
  planner が影響調査の最初に使う。キーワード（機能名、関数名、ファイル名の一部など）を含む行を、案件ごとにまとめて表示する。
  「似た設計項目で過去に触ったファイル」と「調べたが直さなかったファイルとその理由」を確かめるため。
  -File を付けると、そのファイル（システム名/元の相対パス）がチームの地図のどこに入るかも表示する。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/search-impact.ps1 -Keyword 設定読み込み
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/search-impact.ps1 -Keyword loader -File EC/src/config/loader.cpp
#>
param(
    [string[]]$Keyword = @(),
    [string]$File,
    [string]$Root
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }
$Keyword = @($Keyword | ForEach-Object { $_ -split '[,、]' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$shared = Get-SharedKnowledgeDir $Root
if (-not $shared) { Write-Output '汎用ナレッジが設定されていません。'; exit 0 }

if ($File) {
    $c = Get-ScopeClass (Get-TeamScope $Root) $File
    $label = @{ own = '自チームの範囲'; other = "他チーム（$($c.Team)）の範囲"; exclude = '対象外'; unknown = '地図にない'; none = '地図がない' }[$c.Class]
    Write-Output "$File：$label"
}

$hits = 0
foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $shared 'impact') -Filter *.md -File -ErrorAction SilentlyContinue) + @(Get-Item -LiteralPath (Join-Path $shared 'team/features.md') -ErrorAction SilentlyContinue)) {
    if (-not $f) { continue }
    $lines = @(Get-TextLines (Read-Utf8File $f.FullName) | Where-Object { $l = $_; ($Keyword.Count -eq 0 -and $l -match '^\|') -or @($Keyword | Where-Object { $_ -and $l -match [regex]::Escape($_) }).Count -gt 0 })
    $lines = @($lines | Where-Object { $_ -notmatch '^\|\s*(ファイル|機能)\s*\|' -and $_ -notmatch '^\|-' })
    if ($lines.Count -eq 0) { continue }
    Write-Output ''
    Write-Output "== $($f.Directory.Name)/$($f.Name)"
    foreach ($l in $lines) { Write-Output "  $l"; $hits++ }
}
if ($hits -eq 0) { Write-Output '過去の記録に見つかりませんでした。' }
exit 0
