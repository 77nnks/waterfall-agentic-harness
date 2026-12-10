<#
.SYNOPSIS
  案件の状況を一覧で表示し、次にすることを示す。

.DESCRIPTION
  tasks/*.md（-it.md と -complete.md を除く）ごとに、次を表示する。
    設計書の状態（設計の承認）、タスク定義のチェック結果、タスクの状態の内訳、
    レビュー結果、エスカレーション票、結合テストの状況、測定の記録（合格率など）
  最後に「次にすること」を1つ示す。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/status.ps1
.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/status.ps1 -Project P-2026-07
#>
param([string]$Project, [string]$Root, [switch]$AsJson)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }

$tasksDir = Join-Path $Root 'tasks'
$taskFiles = @()
if (Test-Path -LiteralPath $tasksDir) {
    $taskFiles = @(Get-ChildItem -LiteralPath $tasksDir -Filter '*.md' -File | Where-Object { $_.BaseName -notmatch '-(it|complete|files)$' })
}
$all = @()
foreach ($f in $taskFiles) {
    $parsed = Get-TaskList $f.FullName
    $pid_ = $parsed.Meta['project']
    if (-not $pid_) { continue }
    if ($Project -and $pid_ -ne $Project) { continue }
    $rel = "tasks/$($f.Name)"

    $designStatus = '設計書なし'
    $dr = $parsed.Meta['design']
    $approvedN = 0; $changedIds = @(); $pendingIds = @(); $uninvestigated = @()
    if ($dr -and (Test-Path -LiteralPath (Join-Path $Root $dr))) {
        $di = Get-DesignInfo (Join-Path $Root $dr)
        $dds = @($di.Sections | Where-Object { $_.Id -match '^DD-' })
        $approvedN = @($dds | Where-Object { $_.Approval -eq '承認済み' }).Count
        $changedIds = @($di.Sections | Where-Object { $_.Id -and $_.Approval -eq '変更あり' } | ForEach-Object { $_.Id })
        # 完了確認には、基本設計（BD-）を含むすべての項目の承認が要る
        $pendingIds = @($di.Sections | Where-Object { $_.Id -and $_.Approval -eq '未承認' } | ForEach-Object { $_.Id })
        $designStatus = $(if ($dds.Count -gt 0 -and $approvedN -eq $dds.Count) { '承認済み' } elseif ($approvedN -gt 0) { "一部承認（$approvedN / $($dds.Count)）" } else { '未承認' })
        $uninvestigated = Get-UninvestigatedItems -Root $Root -DesignPath (Join-Path $Root $dr) -FilesPath (Join-Path $Root "tasks/$pid_-files.md")
    }

    $plan = 'タスクなし'
    if ($parsed.Tasks.Count -gt 0) {
        & (Join-Path $PSScriptRoot 'check-tasks.ps1') -Path $f.FullName -Root $Root | Out-Null
        $plan = $(if ($LASTEXITCODE -eq 0) { 'チェックOK' } else { 'エラーあり' })
    }

    $counts = [ordered]@{ '未着手' = 0; '実装中' = 0; '保留' = 0; '要確認' = 0; '完了' = 0 }
    foreach ($t in $parsed.Tasks) { if ($counts.Contains($t.Status)) { $counts[$t.Status]++ } }

    $reviews = @{}
    foreach ($t in $parsed.Tasks) {
        $review = Get-TaskReview $Root $t.Id
        if (-not $review) { continue }
        if ($t.Status -eq '実装中' -and ($review.Commit -or $review.Verdict -eq '合格')) {
            if (-not $review.Commit -or $review.Commit -ne (Get-TaskCommit $Root $t.Id)) { continue }
        }
        $reviews[$t.Id] = $review.Verdict
    }
    $toIntegrate = @($parsed.Tasks | Where-Object { $_.Status -eq '実装中' -and $reviews[$_.Id] -eq '合格' } | ForEach-Object { $_.Id })
    $returned = @($parsed.Tasks | Where-Object { $_.Status -eq '実装中' -and $reviews[$_.Id] -eq '差し戻し' } | ForEach-Object { $_.Id })
    $escalations = @($parsed.Tasks | Where-Object { $_.Status -ne '完了' -and (Test-Path -LiteralPath (Join-Path $Root "tasks/escalations/$($_.Id).md")) } | ForEach-Object { $_.Id })

    $itStatus = 'なし'; $itSummary = $null; $itOk = $false
    $itPath = Join-Path $Root "tasks/$pid_-it.md"
    if (Test-Path -LiteralPath $itPath) {
        $it = ((& (Join-Path $PSScriptRoot 'check-it.ps1') -Path $itPath -Root $Root -AsJson) | Out-String) | ConvertFrom-Json
        $itStatus = $it.status; $itSummary = $it.summary; $itOk = [bool]$it.ok
    }
    $metrics = $null
    $mf = Join-Path $Root "tasks/metrics/$pid_.csv"
    if (Test-Path -LiteralPath $mf) { $metrics = (((& (Join-Path $PSScriptRoot 'report-metrics.ps1') -Project $pid_ -Root $Root -AsJson) | Out-String) | ConvertFrom-Json).summary }

    # 次にすること
    $next = $null
    $runText = "まとめ役を動かす（止まった所から続きを進める）：/harness-run"
    if ($approvedN -eq 0) { $next = "設計書（$dr）を書いて点検し（/harness-design-review）、できた設計項目から承認する（設計の承認）：/harness-approve" }
    elseif ($changedIds.Count -gt 0) { $next = "承認後に変わった設計項目（$($changedIds -join ', ')）を確認し、/harness-approve で承認し直す。そのあと /harness-step-design-change（またはまとめ役）でタスクを見直す" }
    elseif ($counts['要確認'] -gt 0) { $next = "要確認のタスクを見直す：/harness-step-design-change（またはまとめ役：$runText）" }
    elseif ($uninvestigated.Count -gt 0) { $next = "承認済みの設計項目（$($uninvestigated -join ', ')）の影響調査：/harness-step-impact（またはまとめ役：$runText）" }
    elseif ($itSummary -and $itSummary.questions -gt 0) { $next = "結合テスト項目に要確認が $($itSummary.questions) 件あります（設計書にない・食い違う振る舞い）。答える：/harness-step-test-items" }
    elseif ($escalations.Count -gt 0) { $next = "エスカレーション票（tasks/escalations/）を確認し、分け直すか引き取る：$($escalations -join ', ')。直したら $runText" }
    elseif ($plan -ne 'チェックOK' -or $counts['未着手'] -gt 0 -or $counts['実装中'] -gt 0) { $next = $runText }
    elseif ($counts['保留'] -gt 0) { $next = "保留のタスクの扱いを決める（$($counts['保留']) 件）" }
    elseif ($itStatus -ne '作成済み' -or -not $itOk) { $next = "結合テスト項目（tasks/$pid_-it.md）を作る（今：$itStatus）：/harness-step-test-items（$runText でも作られる）" }
    elseif ($pendingIds.Count -gt 0) { $next = "未承認の設計項目（$($pendingIds -join ', ')）を承認する：/harness-approve。承認したら、その項目から続きを進める" }
    else { $next = "完了確認を行い、main に merge する：/harness-complete" }

    $all += [pscustomobject]@{
        Project = $pid_; TasksFile = $rel
        Design = $designStatus; Plan = $plan; Counts = $counts
        ToIntegrate = $toIntegrate; Returned = $returned; Escalations = $escalations
        It = $itStatus; ItSummary = $itSummary; Metrics = $metrics; Next = $next
    }
}

if ($AsJson) { ConvertTo-Json -InputObject @($all) -Depth 5; exit 0 }
if ($all.Count -eq 0) { Write-Output '案件がありません。ハーネスのリポジトリの Copilot Chat で /harness-new-project を使って始めてください。'; exit 0 }
$sysParts = @()
foreach ($s in (Get-SystemList $Root)) { $sysParts += ("{0} = {1}{2}{3}" -f $s.Name, $s.Path, $(if ($s.Lang) { "（$($s.Lang)）" } else { '' }), $(if (Test-Path -LiteralPath $s.Path -PathType Container) { '' } else { '［フォルダなし］' })) }
$sysText = $sysParts -join '、'
foreach ($p in $all) {
    Write-Output "■ $($p.Project)（$($p.TasksFile)）"
    Write-Output ("  設計書：{0}　タスク定義：{1}" -f $p.Design, $p.Plan)
    Write-Output ("  既存システム：{0}" -f $(if ($sysText) { $sysText } else { 'なし（/harness-systems で指定する）' }))
    Write-Output ("  タスク：未着手 {0} / 実装中 {1} / 保留 {2} / 要確認 {3} / 完了 {4}" -f $p.Counts['未着手'], $p.Counts['実装中'], $p.Counts['保留'], $p.Counts['要確認'], $p.Counts['完了'])
    if ($p.ToIntegrate.Count -gt 0) { Write-Output ("  統合待ち（レビュー合格）：{0}" -f ($p.ToIntegrate -join ', ')) }
    if ($p.Returned.Count -gt 0) { Write-Output ("  差し戻し：{0}" -f ($p.Returned -join ', ')) }
    if ($p.Escalations.Count -gt 0) { Write-Output ("  エスカレーション：{0}" -f ($p.Escalations -join ', ')) }
    if ($p.ItSummary) { Write-Output ("  結合テスト項目：{0}（{1} 項目{2}）" -f $p.It, $p.ItSummary.items, $(if ($p.ItSummary.questions -gt 0) { "、要確認 $($p.ItSummary.questions) 件" } else { '' })) }
    else { Write-Output ("  結合テスト項目：{0}" -f $p.It) }
    if ($p.Metrics) { Write-Output ("  測定：合格率 {0}%、平均再実行 {1} 回、保留 {2}" -f $p.Metrics.passRate, $p.Metrics.averageReruns, $p.Metrics.held) }
    Write-Output "  次にすること：$($p.Next)"
}
exit 0
