<#
.SYNOPSIS
  独自Lintルールの検出テストを実行する。

.DESCRIPTION
  案件の lint/rules/ と汎用ナレッジの lint/rules/ の各ルール L-xxx について、同じ場所の lint/tests/ に
    L-xxx_bad.<拡張子>  : 1件以上検出されなければならない
    L-xxx_good.<拡張子> : 1件も検出されてはいけない
  があることを確認する。テストファイルがないルールもエラーにする。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint/test-rules.ps1
#>
param([string]$Root, [string]$RulesDir, [string]$TestsDir)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }
$sets = @()
if ($RulesDir) { $sets += [pscustomobject]@{ Rules = $RulesDir; Tests = $(if ($TestsDir) { $TestsDir } else { Join-Path (Split-Path -Parent $RulesDir) 'tests' }) } }
else { foreach ($k in (Get-KnowledgeRoots $Root)) { $sets += [pscustomobject]@{ Rules = (Join-Path $k.LintDir 'rules'); Tests = (Join-Path $k.LintDir 'tests') } } }

$rules = @()
$failed = 0
foreach ($set in $sets) {
foreach ($r in (Get-LintRules $set.Rules)) {
    $rules += $r
    $TestsDir = $set.Tests
    foreach ($kind in @('bad', 'good')) {
        $file = Get-ChildItem -LiteralPath $TestsDir -File -Filter "$($r.Id)_$kind.*" -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $file) { Write-Output "NG  $($r.Id): lint/tests/$($r.Id)_$kind.* がありません"; $failed++; continue }
        $v = @(Invoke-LintRules -Rules @($r) -FullPath $file.FullName -RepoPath $file.Name | Where-Object { $_.Rule -eq $r.Id })
        if ($kind -eq 'bad' -and $v.Count -eq 0) { Write-Output "NG  $($r.Id): $($file.Name) で検出されませんでした"; $failed++ }
        elseif ($kind -eq 'good' -and $v.Count -gt 0) { Write-Output "NG  $($r.Id): $($file.Name) で誤検知しました（$($v[0].Line)行目）"; $failed++ }
        else { Write-Output "OK  $($r.Id): $($file.Name)" }
    }
}
}
Write-Output "ルール $($rules.Count) 件、失敗 $failed 件"
if ($failed -gt 0) { exit 1 }
exit 0
