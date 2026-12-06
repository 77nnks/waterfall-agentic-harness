<#
.SYNOPSIS
  タスクの機械チェック（独自Lint、静的解析、ソースの形式）をまとめて実行し、試行の回数を記録する。

.DESCRIPTION
  implementer はタスクの worktree で、修正のたびにこのスクリプトを1回実行する。
    1. 独自Lint（tools/lint/run-lint.ps1 -Scope Branch）
    2. 静的解析（tools/lint/run-static-analysis.ps1 -Scope Branch。既定は cppcheck）
    3. ソースの形式（tools/lint/check-source.ps1 -Scope Branch。文字コード・改行が変わっていないか、修正コメントで囲まれているか）
  ビルドはハーネスでは行わない（大規模なシステムではビルドに時間がかかるため、静的チェックだけで判定する）。
  対象はタスクの統合ブランチ（.harness/current-task.json の baseBranch）からの変更。

  試行の結果を .harness/metrics.json に記録する（測定の記録）。
    attempts : 実行した回数
    passedAt : 初めて合格した回（再実行回数は passedAt - 1）
  統合（integrate-tasks.ps1）や保留（set-task-status.ps1）のときに tasks/metrics/<案件ID>.csv に集められ、
  tools/report-metrics.ps1 で合格率と再実行回数を集計できる。

  最後に合格してから続けて3回不合格になったら（レビューの差し戻しを直すときも同じ）、エスカレーション票を書いて止まるよう表示する。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/run-checks.ps1
#>
param([string]$Root, [int]$Limit = 3)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }

$taskFile = Join-Path $Root '.harness/current-task.json'
$task = $null
if (Test-Path -LiteralPath $taskFile) { $task = (Read-Utf8File $taskFile) | ConvertFrom-Json }
$base = $(if ($task -and $task.baseBranch) { $task.baseBranch } else { $null })

$results = [ordered]@{}
# 1. 独自Lint
$lintArgs = $(if ($base) { @{ Scope = 'Branch'; BaseRef = $base; Root = $Root } } else { @{ Scope = 'Changed'; Root = $Root } })
$out = & (Join-Path $PSScriptRoot 'lint/run-lint.ps1') @lintArgs
$code = $LASTEXITCODE
$out | ForEach-Object { Write-Output $_ }
$results['独自Lint'] = $(if ($code -eq 0) { '合格' } else { '不合格' })
# 2. 静的解析
$out = & (Join-Path $PSScriptRoot 'lint/run-static-analysis.ps1') @lintArgs
$code = $LASTEXITCODE
$out | ForEach-Object { Write-Output $_ }
$results['静的解析'] = $(if ($code -eq 0) { '合格' } else { '不合格' })

# 3. ソースの形式
$srcArgs = $(if ($base) { @{ Scope = 'Branch'; BaseRef = $base; Root = $Root } } else { @{ Scope = 'Changed'; Root = $Root } })
$out = & (Join-Path $PSScriptRoot 'lint/check-source.ps1') @srcArgs
$code = $LASTEXITCODE
$out | ForEach-Object { Write-Output $_ }
$results['ソースの形式'] = $(if ($code -eq 0) { '合格' } else { '不合格' })

$ok = -not ($results.Values -contains '不合格')

# 記録
$metricsFile = Join-Path $Root '.harness/metrics.json'
$m = $null
if (Test-Path -LiteralPath $metricsFile) { try { $m = (Read-Utf8File $metricsFile) | ConvertFrom-Json } catch { $m = $null } }
if ($null -eq $m) { $m = [pscustomobject]@{ taskId = $(if ($task) { $task.taskId } else { '' }); attempts = 0; passedAt = $null; history = @() } }
$m.attempts = [int]$m.attempts + 1
if ($ok -and -not $m.passedAt) { $m.passedAt = $m.attempts }
$entry = [pscustomobject]@{ n = $m.attempts; time = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss'); ok = $ok; lint = $results['独自Lint']; analysis = $results['静的解析']; source = $results['ソースの形式'] }
$m.history = @($m.history) + $entry
Write-Utf8File $metricsFile ($m | ConvertTo-Json -Depth 5)

Write-Output '---'
foreach ($k in $results.Keys) { Write-Output ("{0}：{1}" -f $k, $results[$k]) }
Write-Output ("試行 {0} 回目：{1}" -f $m.attempts, $(if ($ok) { '合格' } else { '不合格' }))
# 回数は、最後に合格してから続けて不合格になった回数で数える（レビューの差し戻しを直すときも、また3回まで）
$streak = 0
foreach ($h in @($m.history)) { if ($h.ok) { $streak = 0 } else { $streak++ } }
if (-not $ok -and $streak -ge $Limit) {
    Write-Output "続けて $Limit 回、合格しませんでした。修正を止めて、templates/escalation.md の形式でエスカレーション票を tasks/escalations/<タスクID>.md に書き、報告してください。"
}
if ($ok) { exit 0 }
exit 1
