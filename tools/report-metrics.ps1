<#
.SYNOPSIS
  測定の記録（tasks/metrics/*.csv）から、チェック（独自Lint・ソースの形式）の注意がなくなるまでの回数を集計する（参考の数字。作業は止めない）。

.DESCRIPTION
  各タスクの最後の記録を使う。
    注意なし率     : 3回以内のチェックで注意がなくなったタスクの割合
    一発で注意なし : 1回目で注意がなかったタスクの割合
    平均再実行回数 : 注意がなくなるまでの再実行回数（実行回数 - 1）の平均
    保留           : 合格しないまま保留になったタスクの数
  モデルや Skill、instructions を変えた前後でこの数字を比べ、変更で安定したかを判断する。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/report-metrics.ps1 -Project P-2026-07
.EXAMPLE
  # すべての案件をまとめて集計する
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/report-metrics.ps1
#>
param([string]$Project, [string]$Root, [int]$Limit = 3, [switch]$AsJson)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }

$dir = Join-Path $Root 'tasks/metrics'
$files = @()
if (Test-Path -LiteralPath $dir) {
    $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.csv' -File | Where-Object { $_.BaseName -notmatch '-agents$' -and (-not $Project -or $_.BaseName -eq $Project) })
}

# エージェントの呼び出し（まとめ役 run-project.ps1 の記録：tasks/metrics/<案件ID>-agents.csv）
$agentCounts = [ordered]@{}
$agentTotal = 0
if (Test-Path -LiteralPath $dir) {
    foreach ($af in @(Get-ChildItem -LiteralPath $dir -Filter '*-agents.csv' -File | Where-Object { -not $Project -or $_.BaseName -eq "$Project-agents" })) {
        foreach ($l in @(Get-TextLines (Read-Utf8File $af.FullName) | Select-Object -Skip 1 | Where-Object { $_.Trim() -ne '' })) {
            $c = $l -split ','
            if ($c.Count -lt 6) { continue }
            $agentTotal++
            $k = $c[2]
            $agentCounts[$k] = $(if ($agentCounts.Contains($k)) { $agentCounts[$k] } else { 0 }) + 1
        }
    }
}
# 影響調査の振り返り（汎用ナレッジの impact/<案件ID>.md の frontmatter）
$impactText = $null
$shared = Get-SharedKnowledgeDir $Root
if ($shared -and (Test-Path -LiteralPath (Join-Path $shared 'impact'))) {
    $iN = 0; $iFiles = 0; $iChanged = 0; $iUnchanged = 0; $iLate = 0
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $shared 'impact') -Filter *.md -File | Where-Object { -not $Project -or $_.BaseName -eq $Project })) {
        $m = (Read-Frontmatter (Read-Utf8File $f.FullName)).Meta
        $iN++; $iFiles += [int]$m['files']; $iChanged += [int]$m['changed']; $iUnchanged += [int]$m['unchanged']; $iLate += [int]$m['late']
    }
    if ($iN -gt 0) { $impactText = ("影響調査（{0} 案件）：一覧 {1} ファイル、変更 {2}、調べすぎ {3}、後から追加 {4}" -f $iN, $iFiles, $iChanged, $iUnchanged, $iLate) }
}
$agentText = $(if ($agentTotal -gt 0) { ("エージェントの呼び出し：{0} 回（{1}）" -f $agentTotal, (@($agentCounts.Keys | ForEach-Object { "$_ $($agentCounts[$_])" }) -join '、')) } else { $null })

if ($files.Count -eq 0) {
    if ($agentText -and -not $AsJson) { Write-Output $agentText }
    if ($impactText -and -not $AsJson) { Write-Output $impactText }
    Write-Output '試行の記録がありません（タスクを統合または保留にすると記録されます）。'
    exit 0
}

$latest = [ordered]@{}
foreach ($f in $files) {
    $lines = @(Get-TextLines (Read-Utf8File $f.FullName) | Where-Object { $_.Trim() -ne '' })
    foreach ($l in ($lines | Select-Object -Skip 1)) {
        $c = $l -split ','
        if ($c.Count -lt 5) { continue }
        $latest["$($f.BaseName)/$($c[0])"] = [pscustomobject]@{
            Project = $f.BaseName; Task = $c[0]; Status = $c[1]; Attempts = [int]$c[2]
            FirstPass = $(if ($c[3]) { [int]$c[3] } else { $null }); Passed = ($c[4] -eq 'true')
        }
    }
}
$rows = @($latest.Values)
$n = $rows.Count
$passedIn = @($rows | Where-Object { $_.Passed -and $_.FirstPass -le $Limit })
$firstTry = @($rows | Where-Object { $_.FirstPass -eq 1 })
$held = @($rows | Where-Object { $_.Status -eq '保留' })
$reruns = @($passedIn | ForEach-Object { $_.FirstPass - 1 })
$avg = $(if ($reruns.Count -gt 0) { [math]::Round((($reruns | Measure-Object -Sum).Sum / $reruns.Count), 2) } else { 0 })
function Get-Rate { param([int]$a, [int]$b) if ($b -eq 0) { return 0 } return [math]::Round(100.0 * $a / $b, 1) }

$summary = [pscustomobject]@{
    tasks         = $n
    passRate      = (Get-Rate $passedIn.Count $n)
    firstTryRate  = (Get-Rate $firstTry.Count $n)
    averageReruns = $avg
    held          = $held.Count
    agentCalls    = $agentTotal
}
if ($AsJson) {
    [pscustomobject]@{ summary = $summary; tasks = $rows } | ConvertTo-Json -Depth 4
    exit 0
}
Write-Output ("対象：{0}（{1} タスク）" -f $(if ($Project) { $Project } else { 'すべての案件' }), $n)
Write-Output ("注意なし率（{0}回以内）：{1}%" -f $Limit, $summary.passRate)
Write-Output ("一発で注意なし：{0}%" -f $summary.firstTryRate)
Write-Output ("平均再実行回数：{0} 回" -f $summary.averageReruns)
Write-Output ("保留：{0} タスク" -f $summary.held)
if ($agentText) { Write-Output $agentText }
if ($impactText) { Write-Output $impactText }
Write-Output '---'
foreach ($r in $rows) {
    Write-Output ("{0}/{1}：{2}、試行 {3} 回、{4}" -f $r.Project, $r.Task, $r.Status, $r.Attempts, $(if ($r.Passed) { "$($r.FirstPass) 回目で合格" } else { '合格していない' }))
}
exit 0
