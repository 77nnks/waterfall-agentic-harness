<#
.SYNOPSIS
  レビューで合格したタスクを統合ブランチ（release/<案件ID>）に merge し、worktree を片付ける。

.DESCRIPTION
  統合ブランチの作業ツリーで実行する。対象は次の条件を満たすタスク。
    - 状態が「実装中」
    - レビュー結果 tasks/reviews/<タスクID>.md の「判定」が「合格」
  タスクごとに次を行う。
    1. task/<タスクID> を --no-ff で merge する（競合したら merge を取り消して止まる）
    2. 状態を「完了」にし、レビュー結果と測定の記録（tasks/metrics/<案件ID>.csv）と一緒に commit する
    3. worktree を削除し、タスクのブランチを削除する（-KeepWorktrees で残せる）
  最後に、今回 merge した範囲に対して独自Lint（run-lint.ps1）を実行し、注意を表示する（止めない）。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/integrate-tasks.ps1 -Path tasks/P-2026-07.md
.EXAMPLE
  # 指定したタスクだけ
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/integrate-tasks.ps1 -Path tasks/P-2026-07.md -Task T-001,T-003
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string[]]$Task = @(),
    [string]$Root,
    [switch]$KeepWorktrees,
    [switch]$SkipChecks
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }
if (Test-OtherOrchestrator $Root) { Write-Output "エラー: まとめ役（/harness-run）が動いています。同じリポジトリで commit やブランチの切り替えが重なると壊れるので、終わってからもう一度使ってください（動いていないのに出るときは .harness/run-project.lock を消す）。"; exit 1 }

$parsed = Get-TaskList $Path
$projectId = $parsed.Meta['project']
$release = Get-ReleaseBranch $projectId
$branchNow = Get-CurrentBranch $Root
if ($branchNow -ne $release) {
    Write-Output "エラー: 今のブランチは $branchNow です。統合ブランチ $release に切り替えてから実行してください。"
    exit 1
}
$dirty = @(& git -C $Root status --porcelain --untracked-files=no)
if ($dirty.Count -gt 0) {
    Write-Output 'エラー: 統合ブランチに commit していない変更があります。先に commit するか元に戻してください。'
    $dirty | ForEach-Object { Write-Output "  $_" }
    exit 1
}

$want = @()
foreach ($t in $Task) { foreach ($x in ($t -split ',')) { if ($x.Trim()) { $want += $x.Trim() } } }

# 対象のタスクを選ぶ
$targets = @()
foreach ($t in $parsed.Tasks) {
    if ($want.Count -gt 0 -and ($want -notcontains $t.Id)) { continue }
    if ($t.Status -ne '実装中') {
        if ($want.Count -gt 0) { Write-Output "対象外: $($t.Id)（状態が「$($t.Status)」）" }
        continue
    }
    $review = Join-Path $Root "tasks/reviews/$($t.Id).md"
    if (-not (Test-Path -LiteralPath $review)) { Write-Output "対象外: $($t.Id)（レビュー結果 tasks/reviews/$($t.Id).md がない）"; continue }
    $fm = Read-Frontmatter (Read-Utf8File $review)
    $verdict = $fm.Meta['判定']
    if (-not $verdict) { $verdict = Get-Field (Get-TextLines $fm.Body) '判定' }
    if ($verdict -ne '合格') { Write-Output "対象外: $($t.Id)（レビューの判定が「$verdict」）"; continue }
    & git -C $Root show-ref --verify --quiet "refs/heads/task/$($t.Id)"
    if ($LASTEXITCODE -ne 0) { Write-Output "対象外: $($t.Id)（ブランチ task/$($t.Id) がない）"; continue }
    $targets += $t
}
if ($targets.Count -eq 0) { Write-Output '統合できるタスクはありません。'; exit 0 }

$before = ((& git -C $Root rev-parse HEAD) | Select-Object -First 1)
$tasksRepoPath = ConvertTo-RepoPath $Path $Root
$merged = @()
foreach ($t in $targets) {
    $branch = "task/$($t.Id)"
    & git -C $Root merge --no-ff --no-edit -m "Merge $branch（$($t.Id) $($t.Title)）" $branch 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        & git -C $Root merge --abort 2>&1 | Out-Null
        Write-Output "競合: $($t.Id) は merge できませんでした。merge を取り消しました。"
        Write-Output "      task/$($t.Id) を $release に合わせて直してから、もう一度 /harness-step-integrate（まとめ役なら /harness-run）を使ってください。"
        break
    }
    # 状態を完了にし、レビュー結果と一緒に commit する
    $text = Set-TaskStatusText -Text (Read-Utf8File $Path) -TaskId $t.Id -Status '完了'
    Write-Utf8File $Path $text
    $addList = @($tasksRepoPath, "tasks/reviews/$($t.Id).md")
    $csv = Add-TaskMetricsRow -Root $Root -ProjectId $projectId -TaskId $t.Id -Status '完了'
    if ($csv) { $addList += $csv }
    & git -C $Root add -- @addList
    & git -C $Root commit -q -m "[TASKS] $($t.Id) を完了にする"
    if ($LASTEXITCODE -ne 0) { Write-Output "状態の commit に失敗しました: $($t.Id)"; exit 1 }
    $merged += $t
    Write-Output "統合: $($t.Id) $($t.Title)"
}

# worktree とブランチの片付け
if (-not $KeepWorktrees) {
    & git -C $Root worktree prune 2>&1 | Out-Null
    $wtList = & git -C $Root worktree list --porcelain
    foreach ($t in $merged) {
        $wtPath = $null; $cur = $null
        foreach ($l in $wtList) {
            if ($l -match '^worktree (.+)$') { $cur = $Matches[1] }
            elseif ($l -eq "branch refs/heads/task/$($t.Id)") { $wtPath = $cur }
        }
        if ($wtPath) {
            $info = Join-Path $wtPath '.harness/current-task.json'
            if (Test-Path -LiteralPath $info) { Remove-Item -LiteralPath $info -Force }
            & git -C $Root worktree remove $wtPath 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { Write-Output "worktree を削除できませんでした（commit していない変更があるか、VS Code などで開いたままです。閉じてから、もう一度 /harness-step-integrate を使ってください）: $wtPath"; continue }
        }
        & git -C $Root branch -d "task/$($t.Id)" 2>&1 | Out-Null
        Write-Output "片付け: task/$($t.Id)"
    }
}

# 統合した範囲のチェック
$failed = $false
if (-not $SkipChecks -and $merged.Count -gt 0) {
    Write-Output '--- 統合した範囲のチェック'
    $lint = & (Join-Path $PSScriptRoot 'lint/run-lint.ps1') -Scope Range -BaseRef $before -Root $Root
    $lintCode = $LASTEXITCODE
    $lint | ForEach-Object { Write-Output $_ }
    if ($lintCode -ne 0) { Write-Output '注意: 統合した範囲に独自Lintの注意があります。必要なら修正のタスクを追加してください。' }
}

$left = @((Get-TaskList $Path).Tasks | Where-Object { $_.Status -ne '完了' } | ForEach-Object { "$($_.Id)（$($_.Status)）" })
if ($left.Count -gt 0) { Write-Output ("残り: {0}" -f ($left -join ', ')) } else { Write-Output 'すべてのタスクが完了しました。結合テストに進めます。' }
if ($failed) { exit 1 }
exit 0
