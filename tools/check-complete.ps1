<#
.SYNOPSIS
  完了確認：案件の状況をまとめて表示する。人はこの結果を見て、案件を終えるか（main に merge するか）を決める。

.DESCRIPTION
  このハーネスのゴールは「実装の完了」と、その結果を人が確かめるところまで。静的解析（cppcheck など）は既存の仕組みで別に行う。
  次の項目を表示する。1〜6 は「完了」かどうかの目安、7 は参考の注意（○ / △）。どれも作業を止めない。
    1. すべての設計項目が承認済みで、承認後に変わっていない
    2. タスク定義のチェックが通る（check-tasks.ps1）
    3. すべてのタスクが「完了」で、統合ブランチに統合した記録（merge か [T-xxx] の commit）がある
    4. 完了したタスクすべてに、判定「合格」のレビュー結果がある
    5. 結合テスト項目（tasks/<案件ID>-it.md）が作成済みで、チェックが通る（実施は次の工程）
    6. すべての詳細設計（DD-）に、完了したタスクと結合テスト項目が対応している
    7. 参考：案件の変更（01_変更前 と 02_変更後 で違う行）について、独自Lintの注意と、文字コード・改行の注意

  -Report を付けると、結果を tasks/<案件ID>-complete.md に書いて残す。
  -Merge を付けると、統合ブランチ release/<案件ID> を main に merge する。未完了の項目があっても、人が判断して実行したものとして merge する（表示だけ）。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/check-complete.ps1 -Path tasks/P-2026-07.md -Report
.EXAMPLE
  # 確認して、完了なら main に merge する
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/check-complete.ps1 -Path tasks/P-2026-07.md -Report -Merge
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Root,
    [string]$MainBranch = '',
    [switch]$Report,
    [switch]$Merge,
    [switch]$SkipChecks
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }
if (-not $MainBranch) { $MainBranch = Get-MainBranch $Root }
if ($Merge -and (Test-OtherOrchestrator $Root)) { Write-Output "エラー: まとめ役（/harness-run）が動いています。同じリポジトリで commit やブランチの切り替えが重なると壊れるので、終わってからもう一度使ってください（動いていないのに出るときは .harness/run-project.lock を消す）。"; exit 1 }

$parsed = Get-TaskList $Path
$projectId = $parsed.Meta['project']
$release = Get-ReleaseBranch $projectId
$items = New-Object System.Collections.ArrayList
function Add-Item { param([string]$Name, [bool]$Ok, [string[]]$Detail = @(), [switch]$Note) [void]$items.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = @($Detail); Note = [bool]$Note }) }

# 1. 設計書
$designRel = $parsed.Meta['design']
$dd = @()
if ($designRel -and (Test-Path -LiteralPath (Join-Path $Root $designRel))) {
    $dinfo = Get-DesignInfo (Join-Path $Root $designRel)
    $dd = @($dinfo.Sections | Where-Object { $_.Id -match '^DD-' } | ForEach-Object { $_.Id })
    $ng = @($dinfo.Sections | Where-Object { $_.Id -and $_.Approval -ne '承認済み' } | ForEach-Object { "$($_.Id)：$($_.Approval)" })
    Add-Item 'すべての設計項目が承認済み（承認後の変更なし）' ($ng.Count -eq 0) $ng
} else { Add-Item 'すべての設計項目が承認済み（承認後の変更なし）' $false @("設計書 $designRel がありません") }

# 2. タスク定義
$out = & (Join-Path $PSScriptRoot 'check-tasks.ps1') -Path $Path -Root $Root
Add-Item 'タスク定義のチェック' ($LASTEXITCODE -eq 0) @($out | Where-Object { $_ -match '^エラー' })

# 3. すべてのタスクが完了し、統合した記録がある
$subjects = @(& git -C $Root log --format=%s HEAD 2>$null)
$notDone = @()
foreach ($t in $parsed.Tasks) {
    if ($t.Status -ne '完了') { $notDone += "$($t.Id)（$($t.Status)）"; continue }
    $id = [regex]::Escape($t.Id)
    $hit = @($subjects | Where-Object { $_ -match "^Merge task/$id\b" -or $_ -match "^\[$id\]" })
    if ($hit.Count -eq 0) { $notDone += "$($t.Id)（完了だが、統合した記録がない）" }
}
Add-Item 'すべてのタスクが完了し、統合済み' ($notDone.Count -eq 0) $notDone

# 4. レビュー
$noReview = @()
foreach ($t in ($parsed.Tasks | Where-Object { $_.Status -eq '完了' })) {
    $rf = Join-Path $Root "tasks/reviews/$($t.Id).md"
    $v = $null
    if (Test-Path -LiteralPath $rf) { $v = (Read-Frontmatter (Read-Utf8File $rf)).Meta['判定'] }
    if ($v -ne '合格') { $noReview += "$($t.Id)（$(if ($v) { $v } else { 'レビュー結果なし' })）" }
}
Add-Item '完了したタスクのレビューがすべて合格' ($noReview.Count -eq 0) $noReview

# 5. 結合テスト項目
$itRel = "tasks/$projectId-it.md"
$itPath = Join-Path $Root $itRel
$itCovered = @{}
if (Test-Path -LiteralPath $itPath) {
    $out = & (Join-Path $PSScriptRoot 'check-it.ps1') -Path $itPath -Root $Root -AsJson
    $it = ($out | Out-String) | ConvertFrom-Json
    $detail = @($it.errors) + @($it.warnings)
    if ($it.status -ne '作成済み') { $detail = @("status: $($it.status)（作成済みではない）") + $detail }
    if ($it.summary.items -gt 0) { $detail += "参考：$($it.summary.items) 項目のうち、人が追加した項目 $($it.summary.humanAdded)（備考に「人が追加」。多ければ観点の漏れを /harness-knowledge で残す）" }
    Add-Item '結合テスト項目が作成済み' ($it.ok -and $it.status -eq '作成済み') $detail
    foreach ($l in (Get-TextLines (Read-Utf8File $itPath))) {
        if ($l -match '^\|\s*IT-\d+\s*\|\s*([^|]+)\|') { foreach ($d in (Split-IdList $Matches[1])) { $itCovered[$d] = $true } }
    }
} else { Add-Item '結合テスト項目が作成済み' $false @("$itRel がありません") }

# 6. 対応表
$taskCovered = @{}
foreach ($t in ($parsed.Tasks | Where-Object { $_.Status -eq '完了' })) { foreach ($d in $t.DesignIds) { $taskCovered[$d] = $true } }
$gaps = @()
foreach ($d in $dd) {
    $miss = @()
    if (-not $taskCovered.ContainsKey($d)) { $miss += '完了したタスク' }
    if (-not $itCovered.ContainsKey($d)) { $miss += '結合テスト項目' }
    if ($miss.Count -gt 0) { $gaps += "$d（$($miss -join '・')がない）" }
}
Add-Item 'すべての詳細設計にタスクと結合テスト項目が対応' ($gaps.Count -eq 0) $gaps

# 7. 参考：独自Lint とソースの形式（注意だけ）
$checkLog = @()
if (-not $SkipChecks) {
    $scopeArgs = $null
    if (Test-Path -LiteralPath (Join-Path $Root (Get-AfterDir))) { $scopeArgs = @{ Scope = 'BeforeAfter'; Root = $Root } }
    else {
        $base = ((& git -C $Root merge-base $MainBranch HEAD 2>$null) | Select-Object -First 1)
        if ($base) { $scopeArgs = @{ Scope = 'Range'; BaseRef = $base; Root = $Root } }
    }
    if (-not $scopeArgs) { Add-Item '参考：独自Lint・ソースの形式' $false @("$MainBranch との分岐点が見つからないため、見ていません") -Note }
    else {
        $l1 = @(& (Join-Path $PSScriptRoot 'lint/run-lint.ps1') @scopeArgs)
        $c1 = $LASTEXITCODE
        $checkLog = @($l1)
        Add-Item '参考：独自Lint の注意' ($c1 -eq 0) @($l1 | Where-Object { $_ -match ':\d+: \[|^エラー' }) -Note
        $srcArgs = @{ Root = $Root }
        if ($scopeArgs.Scope -eq 'BeforeAfter') { $srcArgs['Scope'] = 'BeforeAfter' } else { $srcArgs['Scope'] = 'Range'; $srcArgs['BaseRef'] = $scopeArgs.BaseRef }
        $l3 = @(& (Join-Path $PSScriptRoot 'lint/check-source.ps1') @srcArgs)
        $c3 = $LASTEXITCODE
        $checkLog += @($l3)
        Add-Item '参考：ソースの形式（文字コード・改行）' ($c3 -eq 0) @($l3 | Where-Object { $_ -match ':\d+: \[' }) -Note
    }
}

$done = -not (@($items | Where-Object { -not $_.Ok -and -not $_.Note }).Count -gt 0)
function Get-Mark { param($i) if ($i.Ok) { return '○' } elseif ($i.Note) { return '△' } else { return '×' } }
$verdict = $(if ($done) { '完了' } else { '未完了' })

foreach ($i in $items) {
    Write-Output ("{0} {1}" -f (Get-Mark $i), $i.Name)
    foreach ($d in ($i.Detail | Select-Object -First 10)) { if ($d) { Write-Output "    $d" } }
}
Write-Output "完了確認：$verdict"

if ($Report) {
    $lines = @("# 完了確認：$projectId", '', ("結果：**{0}**（{1}）" -f $verdict, (Get-Date -Format 'yyyy-MM-dd HH:mm')), '', '| 確認項目 | 結果 | 詳細 |', '|---|---|---|')
    foreach ($i in $items) {
        $lines += ('| {0} | {1} | {2} |' -f $i.Name, (Get-Mark $i), (($i.Detail | Select-Object -First 5) -join '<br>' -replace '\|', '／'))
    }
    if ($checkLog.Count -gt 0) { $lines += @('', '## 独自Lint・ソースの形式の出力', '', '```text') + @($checkLog) + @('```') }
    $rp = "tasks/$projectId-complete.md"
    Write-Utf8File (Join-Path $Root $rp) ($lines -join "`n")
    Write-Output "結果を $rp に書きました。"
}

if ($Merge) {
    if (-not $done) { Write-Output '注意: 未完了の項目（×）がありますが、人の判断として main に merge します。' }
    if ((Get-CurrentBranch $Root) -ne $release) { Write-Output "エラー: 統合ブランチ $release で実行してください。"; exit 1 }
    if ($Report) {
        & git -C $Root add -- "tasks/$projectId-complete.md" 2>&1 | Out-Null
        & git -C $Root commit -q -m "[TASKS] $projectId の完了確認の結果を残す" 2>&1 | Out-Null
    }
    $dirty = @(& git -C $Root status --porcelain --untracked-files=no)
    if ($dirty.Count -gt 0) { Write-Output 'エラー: commit していない変更があります。commit してから実行してください。'; exit 1 }
    & git -C $Root switch -q $MainBranch 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Output "エラー: $MainBranch に切り替えられません。"; exit 1 }
    & git -C $Root merge --no-ff --no-edit -m "Merge $release（$projectId の完了）" $release 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        & git -C $Root merge --abort 2>&1 | Out-Null
        & git -C $Root switch -q $release 2>&1 | Out-Null
        Write-Output "競合: $release を $MainBranch に merge できませんでした。merge を取り消しました。$MainBranch を $release に取り込んで競合を直し、もう一度完了確認をしてください。"
        exit 1
    }
    Write-Output "$release を $MainBranch に merge しました（今のブランチ：$MainBranch）。"
    # 影響調査の記録を汎用ナレッジに残す（失敗しても merge は取り消さない）
    try { & (Join-Path $PSScriptRoot 'record-impact.ps1') -Path $Path -Root $Root | ForEach-Object { Write-Output $_ } }
    catch { Write-Output "注意: 影響調査の記録を残せませんでした：$($_.Exception.Message)" }
}
if ($Merge -or $done) { exit 0 }
exit 1
