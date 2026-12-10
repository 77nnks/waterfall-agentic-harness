<#
.SYNOPSIS
  レビューで合格したタスクを統合ブランチ（release/<案件ID>）に merge し、worktree を片付ける。

.DESCRIPTION
  統合ブランチの作業ツリーで実行する。対象は次の条件を満たすタスク。
    - 状態が「実装中」
    - レビュー結果 tasks/reviews/<タスクID>.md の「判定」が「合格」で、commit がタスクブランチの先端と一致する
    - タスクの差分が「修正するファイル」の範囲に収まる
  タスクごとに次を行う。
    1. レビュー済みのコミットを --no-ff で merge する（競合したタスクは取り消し、ほかのタスクは続ける）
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
    $review = Get-TaskReview $Root $t.Id
    if (-not $review) { Write-Output "対象外: $($t.Id)（レビュー結果 tasks/reviews/$($t.Id).md がない）"; continue }
    if ($review.Verdict -ne '合格') { Write-Output "対象外: $($t.Id)（レビューの判定が「$($review.Verdict)」）"; continue }
    $commit = Get-TaskCommit $Root $t.Id
    if (-not $commit) { Write-Output "対象外: $($t.Id)（ブランチ task/$($t.Id) がない）"; continue }
    if ($review.Commit -ne $commit) {
        Write-Output "対象外: $($t.Id)（レビュー対象の commit が現在の先端と一致しません。/harness-step-review で確認してください）"
        continue
    }
    $targets += [pscustomobject]@{ Task = $t; Commit = $commit }
}
if ($targets.Count -eq 0) { Write-Output '統合できるタスクはありません。' }

$before = ((& git -C $Root rev-parse HEAD) | Select-Object -First 1)
$tasksRepoPath = ConvertTo-RepoPath $Path $Root
$merged = @()
foreach ($target in $targets) {
    $t = $target.Task
    $branch = "task/$($t.Id)"
    if ((Get-TaskCommit $Root $t.Id) -ne $target.Commit) {
        Write-Output "対象外: $($t.Id)（統合前にブランチが変わりました。/harness-step-review で確認してください）"
        continue
    }
    $paths = @(& git -C $Root diff --name-only --no-renames -z "$release...$($target.Commit)")
    if ($LASTEXITCODE -ne 0) {
        Write-Output "対象外: $($t.Id)（変更範囲を確認できません）"
        continue
    }
    $allowed = @($t.Files | ForEach-Object { ConvertTo-RepoPath $_ $Root })
    $windows = [System.IO.Path]::DirectorySeparatorChar -eq '\'
    $outside = @(($paths -join "`n") -split "`0" | Where-Object {
        $_ -and ($_ -match '^01_変更前/' -or $(if ($windows) { $allowed -notcontains $_ } else { $allowed -cnotcontains $_ }))
    })
    if ($outside.Count -gt 0) {
        Write-Output "範囲外: $($t.Id)（修正するファイルに含まれない変更：$($outside -join '、')）"
        Write-Output '      差分またはタスクの範囲を見直し、/harness-step-review で確認してください。'
        continue
    }
    & git -C $Root merge --no-ff --no-edit -m "Merge $branch（$($t.Id) $($t.Title)）" $target.Commit 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        & git -C $Root rev-parse -q --verify MERGE_HEAD | Out-Null
        if ($LASTEXITCODE -eq 0) {
            & git -C $Root merge --abort 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { Write-Output "エラー: $($t.Id) の merge を取り消せませんでした。統合ブランチの状態を確認してください。"; exit 1 }
        }
        Write-Output "競合: $($t.Id) は merge できませんでした。merge を取り消しました。"
        Write-Output "      task/$($t.Id) を $release に合わせて直してから、もう一度 /harness-step-integrate（まとめ役なら /harness-run）を使ってください。"
        continue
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
    $done = (Get-TaskList $Path).Tasks | Where-Object { $_.Status -eq '完了' }
    foreach ($t in $done) {
        if ($want.Count -gt 0 -and $want -notcontains $t.Id) { continue }
        $tip = Get-TaskCommit $Root $t.Id
        if (-not $tip) { continue }
        & git -C $Root merge-base --is-ancestor $tip HEAD
        if ($LASTEXITCODE -ne 0) { continue }
        $wtPath = Get-TaskWorktreePath $Root $t.Id
        if ($wtPath) {
            & git -C $Root worktree remove $wtPath 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) {
                Write-Output "worktree を削除できませんでした。未コミットの変更や開いているウィンドウを確認してから、もう一度 /harness-step-integrate を使ってください：$wtPath"
                continue
            }
        }
        & git -C $Root branch -d "task/$($t.Id)" 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) { Write-Output "片付け: task/$($t.Id)" }
        else { Write-Output "注意: task/$($t.Id) のブランチを削除できませんでした。" }
    }
}

# 統合した範囲のチェック
if (-not $SkipChecks -and $merged.Count -gt 0) {
    Write-Output '--- 統合した範囲のチェック'
    $lint = & (Join-Path $PSScriptRoot 'lint/run-lint.ps1') -Scope Range -BaseRef $before -Root $Root
    $lintCode = $LASTEXITCODE
    $lint | ForEach-Object { Write-Output $_ }
    if ($lintCode -ne 0) { Write-Output '注意: 統合した範囲に独自Lintの注意があります。必要なら修正のタスクを追加してください。' }
}

$left = @((Get-TaskList $Path).Tasks | Where-Object { $_.Status -ne '完了' } | ForEach-Object { "$($_.Id)（$($_.Status)）" })
if ($left.Count -gt 0) { Write-Output ("残り: {0}" -f ($left -join ', ')) } else { Write-Output 'すべてのタスクが完了しました。結合テストに進めます。' }
exit 0
