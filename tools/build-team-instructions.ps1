<#
.SYNOPSIS
  汎用ナレッジのチームの地図（team/scope.json、team/features.md）から、.github/instructions/team.instructions.md を作る。

.DESCRIPTION
  エージェントが、どのファイルでも自チームの担当範囲・他チームの範囲・対象外と、機能の索引を参照できるようにする。
  new-project.ps1・run-project.ps1・apply-team-profile.ps1 から呼ばれる。地図がなければ何もしない。
  生成したファイルは直接編集しない（汎用ナレッジの地図を直して作り直す）。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/build-team-instructions.ps1
#>
param([string]$Root)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }
$shared = Get-SharedKnowledgeDir $Root
if (-not $shared) { exit 0 }
$scope = Get-TeamScope $Root
$featFile = Join-Path $shared 'team/features.md'
$hasFeat = Test-Path -LiteralPath $featFile
if ($null -eq $scope -and -not $hasFeat) { exit 0 }

$lines = @(
    '---'
    'applyTo: "**"'
    '---'
    ''
    '# チームの担当範囲と機能の索引'
    ''
    '<!-- tools/build-team-instructions.ps1 が汎用ナレッジの team/ から作る。直接編集しない -->'
    ''
    '## 影響調査のときに'
    ''
    '- 最初に `tools/search-impact.ps1 -Keyword <機能名・関数名など>` で、過去の案件の影響調査の記録を調べる（触ったファイル、調べたが直さなかったファイルと理由）'
    '- 他チームの範囲のファイルは、読むだけにする。影響があっても直さず、対象ファイルの一覧の「他チームへの依頼」に書く'
    '- 対象外のファイルは調べなくてよい'
    '- 地図にないファイルを一覧に入れるときは、理由をくわしく書く（地図を育てるため）'
)
if ($scope) {
    $lines += @('', "## 担当範囲（チーム：$($scope.team)）", '', '| 区分 | パターン |', '|---|---|')
    foreach ($p in @($scope.own)) { if ($p) { $lines += "| 自チーム | ``$p`` |" } }
    foreach ($o in @($scope.others)) { if ($o) { foreach ($p in @($o.paths)) { if ($p) { $lines += "| 他チーム（$($o.team)） | ``$p`` |" } } } }
    foreach ($p in @($scope.exclude)) { if ($p) { $lines += "| 対象外 | ``$p`` |" } }
}
if ($hasFeat) {
    $ft = @(Get-TextLines (Read-Utf8File $featFile) | Where-Object { $_ -match '^\|' })
    if ($ft.Count -gt 0) { $lines += @('', '## 機能の索引', '') + $ft }
}
$out = Join-Path $Root '.github/instructions/team.instructions.md'
New-Item -ItemType Directory -Path (Split-Path -Parent $out) -Force | Out-Null
Write-Utf8File $out (($lines -join "`n") + "`n")
Write-Output 'チームの instructions を作りました：.github/instructions/team.instructions.md'
exit 0
