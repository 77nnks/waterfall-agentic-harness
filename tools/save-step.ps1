<#
.SYNOPSIS
  チャットで工程の依頼（.github/prompts/）を終えたときに、実行の記録を残し、その工程の成果を commit する。

.DESCRIPTION
  工程ごとの決まった依頼の最後に、エージェントが実行する（人が実行してもよい）。
    - tasks/metrics/<案件ID>-agents.csv に、時刻・工程・依頼の版・モデル・ハーネスの版を1行足す
    - 統合ブランチ release/<案件ID> では、その工程で書いたファイルを決まった件名で commit する
      （impact・plan・design-change：tasks、knowledge / it：tasks / review：tasks/reviews / knowledge・team-map：knowledge/inbox）
    - タスクの worktree（implement）では、記録だけを統合ブランチの作業フォルダに足す（commit は implementer が自分で行う）
  まとめ役（run-project.ps1）から動いているときは、まとめ役が記録と commit をするので、何もしない。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/save-step.ps1 -Project P-2026-07 -Step plan
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/save-step.ps1 -Task T-001 -Step implement
#>
param(
    [string]$Project,
    [string]$Task,
    [Parameter(Mandatory)][ValidateSet('design-review', 'impact', 'plan', 'it', 'design-change', 'start-wave', 'implement', 'review', 'knowledge', 'team-map', 'next')][string]$Step,
    [string]$Root
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if ($env:HARNESS_ORCHESTRATED -eq '1') { Write-Output 'まとめ役から動いているため、記録と commit はまとめ役が行います。'; exit 0 }
if (-not $Root) { $Root = Get-RepoRoot }

# 統合ブランチの作業フォルダ（worktree の中なら、git worktree list の最初の行）
$main = $Root
$wl = @(& git -C $Root worktree list --porcelain 2>$null | Where-Object { $_ -like 'worktree *' })
if ($wl.Count -gt 0) { $main = $wl[0].Substring(9).Trim() }
$lock = Get-OrchestratorLock $main
if ($lock) { Write-Output "エラー: まとめ役（プロセス $($lock.pid)）が動いています。まとめ役の実行中は、チャットで同じ案件を進めないでください（commit が衝突します）。"; exit 1 }
$inWorktree = ([System.IO.Path]::GetFullPath($main).TrimEnd('\', '/') -ne [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/'))

if (-not $Project) {
    $ct = Join-Path $Root '.harness/current-task.json'
    if (Test-Path -LiteralPath $ct) {
        $info = (Read-Utf8File $ct) | ConvertFrom-Json
        if (-not $Task) { $Task = $info.taskId }
        $tf = Join-Path $Root $info.tasksFile
        if (Test-Path -LiteralPath $tf) { $Project = (Get-TaskList $tf).Meta['project'] }
    }
    if (-not $Project) {
        $b = Get-CurrentBranch $Root
        if ($b -match '^release/(.+)$') { $Project = $Matches[1] }
    }
}
if (-not $Project) { Write-Output 'エラー: 案件IDが分かりません。-Project を指定してください。'; exit 1 }

$agent = ''; $version = ''
try { $sp = Get-StepPrompt -Root $main -Step $Step -Values @{ project = $Project; task = $Task }; $agent = $sp.Agent; $version = $sp.Version } catch { }
$csvRel = Add-StepRecord -Root $main -ProjectId $Project -Task $(if ($Task) { $Task } else { $Project }) -Agent $agent -Step $Step -Prompt $version -Via 'chat'
Write-Output "記録しました：$csvRel（$Step、$version）"
if ($inWorktree) { Write-Output '記録は統合ブランチの作業フォルダに足しました（次の commit に入ります）。'; exit 0 }

$paths = @{
    'impact' = @('tasks', 'knowledge'); 'plan' = @('tasks', 'knowledge'); 'design-change' = @('tasks', 'knowledge'); 'it' = @('tasks')
    'review' = @('tasks/reviews'); 'knowledge' = @('knowledge/inbox'); 'team-map' = @('knowledge/inbox')
}
$names = @{ 'impact' = '影響調査'; 'plan' = 'タスク分解'; 'design-change' = '設計の変更の見直し'; 'it' = '結合テスト項目'; 'review' = 'レビュー'; 'knowledge' = 'ナレッジの提案'; 'team-map' = 'チームの地図の下書き' }
$release = Get-ReleaseBranch $Project
if ((Get-CurrentBranch $Root) -ne $release) { Write-Output "注意: 統合ブランチ $release ではないため、commit しません。"; exit 0 }
$add = @($csvRel)
if ($paths.ContainsKey($Step)) { $add += $paths[$Step] }
& git -C $Root add -A -- @($add) 2>&1 | Out-Null
& git -C $Root diff --cached --quiet
if ($LASTEXITCODE -eq 0) { Write-Output 'commit する変更はありません。'; exit 0 }
$label = $(if ($names.ContainsKey($Step)) { $names[$Step] } else { $Step })
$subject = $(if ($Task) { "[TASKS] $Task の$label（チャット）" } else { "[TASKS] $Project の$label（チャット）" })
& git -C $Root commit -q -m $subject 2>&1 | ForEach-Object { Write-Output "  $_" }
if ($LASTEXITCODE -ne 0) { Write-Output '注意: commit に失敗しました。'; exit 1 }
Write-Output "commit しました：$subject"
exit 0
