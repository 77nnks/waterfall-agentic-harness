<#
.SYNOPSIS
  タスクのチェック（独自Lint、ソースの形式）をまとめて実行し、結果を表示する。止めない（警告だけ）。

.DESCRIPTION
  implementer はタスクの worktree で、修正したあとにこのスクリプトを実行し、出た注意を参考に直す。
    1. 独自Lint（tools/lint/run-lint.ps1 -Scope Branch）
    2. ソースの形式（tools/lint/check-source.ps1 -Scope Branch。文字コード・改行が変わっていないか、修正コメントで囲まれているか）
  静的解析（cppcheck など）とビルドはハーネスでは行わない。既存の仕組みで別に実行する。
  対象はタスクの統合ブランチ（.harness/current-task.json の baseBranch）からの変更。
  結果は合否ではなく注意として表示し、いつも 0 で終わる（作業を止めない）。
  実行の記録を .harness/metrics.json に残す（attempts：実行した回数、clean：注意がなかった回の数）。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/run-checks.ps1
#>
param([string]$Root)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }

$taskFile = Join-Path $Root '.harness/current-task.json'
$task = $null
if (Test-Path -LiteralPath $taskFile) { try { $task = (Read-Utf8File $taskFile) | ConvertFrom-Json } catch { $task = $null } }
$base = $(if ($task -and $task.baseBranch) { $task.baseBranch } else { $null })
$scopeArgs = $(if ($base) { @{ Scope = 'Branch'; BaseRef = $base; Root = $Root } } else { @{ Scope = 'Changed'; Root = $Root } })

$results = [ordered]@{}
foreach ($c in @(@{ Name = '独自Lint'; Script = 'lint/run-lint.ps1' }, @{ Name = 'ソースの形式'; Script = 'lint/check-source.ps1' })) {
    try {
        $out = & (Join-Path $PSScriptRoot $c.Script) @scopeArgs
        $code = $LASTEXITCODE
        $out | ForEach-Object { Write-Output $_ }
        $results[$c.Name] = $(if ($code -eq 0) { '注意なし' } else { '注意あり' })
    } catch {
        Write-Output "注意: $($c.Name) を実行できませんでした：$($_.Exception.Message)"
        $results[$c.Name] = '実行できない'
    }
}
$clean = -not ($results.Values | Where-Object { $_ -ne '注意なし' })

# 記録（失敗しても止めない）
try {
    $metricsFile = Join-Path $Root '.harness/metrics.json'
    $m = $null
    if (Test-Path -LiteralPath $metricsFile) { try { $m = (Read-Utf8File $metricsFile) | ConvertFrom-Json } catch { $m = $null } }
    if ($null -eq $m) { $m = [pscustomobject]@{ taskId = $(if ($task) { $task.taskId } else { '' }); attempts = 0; passedAt = $null; history = @() } }
    $m.attempts = [int]$m.attempts + 1
    if ($clean -and -not $m.passedAt) { $m.passedAt = $m.attempts }
    $m.history = @($m.history) + [pscustomobject]@{ n = $m.attempts; time = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss'); ok = $clean; lint = $results['独自Lint']; source = $results['ソースの形式'] }
    New-Item -ItemType Directory -Path (Split-Path -Parent $metricsFile) -Force | Out-Null
    Write-Utf8File $metricsFile ($m | ConvertTo-Json -Depth 5)
} catch { }

Write-Output '---'
foreach ($k in $results.Keys) { Write-Output ("{0}：{1}" -f $k, $results[$k]) }
if ($clean) { Write-Output '注意はありません。' } else { Write-Output '注意があります。直せるものは直し、直さないものはレビューで理由を伝えてください（作業は止めません）。' }
exit 0
