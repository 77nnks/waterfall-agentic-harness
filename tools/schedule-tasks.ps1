<#
.SYNOPSIS
  タスクの実行順（ウェーブ）を決め、必要ならタスクごとの worktree を作る。

.DESCRIPTION
  - 状態が「完了」のタスクは終わったものとして扱い、「未着手」のタスクだけを並べる
  - 依存タスクが終わったタスクを、同じウェーブで同時に実行する（同時実行数の上限なし）
  - 「修正するファイル」が重なるタスクは同じウェーブに入れず、次のウェーブに回す（自動で直列にする）
  - 「実装中」「保留」のタスクに依存するタスクと、それらと「修正するファイル」が重なるタスクは、
    それが完了するまで並べない

  -CreateWorktrees を付けると、指定したウェーブ（既定は1＝次に実行できるもの）のタスクごとに
  ブランチ task/<タスクID> と worktree を作り、.harness/current-task.json を置く。
  この JSON をフック（tools/hooks/pre-tool-use.ps1）が読み、修正するファイル以外の編集を止める。
  作ったタスクの状態は「実装中」にして commit する。

  worktree を作れるのは、次の条件を満たすときだけ（計画は人の承認なしで、機械チェックが通れば始める）
    - tools/check-tasks.ps1 でエラーがない（設計書が承認済み、全設計項目にタスクがある、必須項目がある など）
    - 今のブランチが統合ブランチ release/<案件ID>（タスクのブランチはここから作る）

.EXAMPLE
  # 実行順を表示する
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/schedule-tasks.ps1 -Path tasks/P-2026-07.md

.EXAMPLE
  # 次に実行できるタスクの worktree を作る
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/schedule-tasks.ps1 -Path tasks/P-2026-07.md -CreateWorktrees
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Root,
    [switch]$AsJson,
    [switch]$CreateWorktrees,
    [int]$Wave = 1,
    [string]$WorktreeDir,
    [switch]$NoCommit
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }

# 事前チェック
# 事前チェック（注意だけ。止めない）。ただし、未承認の設計項目のタスクは始めない（設計の承認は人のゲート）
$checkOut = & (Join-Path $PSScriptRoot 'check-tasks.ps1') -Path $Path -Root $Root
if ($LASTEXITCODE -ne 0 -and -not $AsJson) {
    $checkOut | Where-Object { $_ -match '^エラー' } | Select-Object -First 10 | ForEach-Object { Write-Output ("注意: " + ($_ -replace '^エラー:\s*', '')) }
}

$parsed = Get-TaskList $Path
$approvals = @{}
if ($parsed.Meta['design'] -and (Test-Path -LiteralPath (Join-Path $Root $parsed.Meta['design']))) { $approvals = Get-DesignApprovals (Join-Path $Root $parsed.Meta['design']) }
$tasks = @()
foreach ($t in $parsed.Tasks) {
    $na = @($t.DesignIds | Where-Object { $approvals.ContainsKey($_) -and $approvals[$_].Approval -ne '承認済み' })
    if ($t.Status -eq '未着手' -and $na.Count -gt 0) { if (-not $AsJson) { Write-Output "注意: $($t.Id) は設計項目 $($na -join ', ') が未承認のため、まだ始めません" }; continue }
    if (@($t.Files).Count -eq 0 -and $t.Status -eq '未着手') { if (-not $AsJson) { Write-Output "注意: $($t.Id) は修正するファイルがないため、始めません" }; continue }
    $tasks += $t
}
$byId = @{}
foreach ($t in $tasks) { $byId[$t.Id] = $t }

$done = @{}
foreach ($t in $tasks) { if ($t.Status -eq '完了') { $done[$t.Id] = $true } }
$inProgress = @($tasks | Where-Object { $_.Status -eq '実装中' -or $_.Status -eq '保留' -or $_.Status -eq '要確認' } | ForEach-Object { $_.Id })
$busyFiles = @{}
foreach ($id in $inProgress) { foreach ($f in $byId[$id].Files) { $busyFiles[(Get-PathKey (ConvertTo-RepoPath $f $Root))] = $id } }

$waves = @()
$remaining = New-Object System.Collections.ArrayList
foreach ($t in ($tasks | Where-Object { $_.Status -eq '未着手' } | Sort-Object Id)) { [void]$remaining.Add($t) }
$blocked = @()

while ($remaining.Count -gt 0) {
    $used = @{}
    foreach ($k in $busyFiles.Keys) { $used[$k] = $busyFiles[$k] }
    $current = @()
    $deferred = @()
    foreach ($t in @($remaining)) {
        $ready = $true
        foreach ($d in $t.DependsOn) { if (-not $done.ContainsKey($d)) { $ready = $false } }
        if (-not $ready) { continue }
        $conflict = $null
        foreach ($f in $t.Files) {
            $k = Get-PathKey (ConvertTo-RepoPath $f $Root)
            if ($used.ContainsKey($k)) { $conflict = "$($used[$k]) と $f が重なる"; break }
        }
        if ($conflict) { $deferred += [pscustomobject]@{ Id = $t.Id; Reason = $conflict }; continue }
        foreach ($f in $t.Files) { $used[(Get-PathKey (ConvertTo-RepoPath $f $Root))] = $t.Id }
        $current += $t
    }
    if ($current.Count -eq 0) {
        # 実装中・保留のタスクを待っているものは、ここで止める
        $blocked = @($remaining | ForEach-Object { $_.Id })
        break
    }
    foreach ($t in $current) { $done[$t.Id] = $true; $remaining.Remove($t) }
    $waves += [pscustomobject]@{ Number = $waves.Count + 1; Tasks = @($current | ForEach-Object { $_.Id }); Deferred = $deferred }
}

if (-not $CreateWorktrees) {
    if ($AsJson) {
        ConvertTo-Json -InputObject @($waves) -Depth 5
    } else {
        if ($inProgress.Count -gt 0) { Write-Output ("実装中・保留: {0}" -f ($inProgress -join ', ')) }
        foreach ($w in $waves) {
            Write-Output ("ウェーブ{0}: {1}" -f $w.Number, ($w.Tasks -join ', '))
            foreach ($d in $w.Deferred) { Write-Output ("  後回し: {0}（{1}）" -f $d.Id, $d.Reason) }
        }
        if ($blocked.Count -gt 0) { Write-Output ("待ち（実装中・保留のタスクの完了待ち）: {0}" -f ($blocked -join ', ')) }
        if ($waves.Count -eq 0 -and $blocked.Count -eq 0) { Write-Output '未着手のタスクはありません。' }
    }
    exit 0
}

# ---------------------------------------------------------------- worktree の作成（タスク定義のチェックが通ること）
$projectId = $parsed.Meta['project']
$chk = & (Join-Path $PSScriptRoot 'check-tasks.ps1') -Path $Path -Root $Root
if ($LASTEXITCODE -ne 0) {
    $chk | ForEach-Object { Write-Output $_ }
    Write-Output 'エラー: タスク定義のチェックが通らないため、worktree を作りません。エラーを直してから実行してください。'
    exit 1
}
$release = Get-ReleaseBranch $projectId
$branchNow = Get-CurrentBranch $Root
if ($branchNow -ne $release) {
    Write-Output "エラー: 今のブランチは $branchNow です。統合ブランチ $release に切り替えてから実行してください。"
    Write-Output "       まだない場合：git switch -c $release"
    exit 1
}
if ($waves.Count -eq 0) { Write-Output '実行できる未着手のタスクはありません。'; exit 0 }
if ($Wave -lt 1 -or $Wave -gt $waves.Count) { Write-Output "ウェーブ $Wave はありません（1〜$($waves.Count)）"; exit 1 }
if (-not $WorktreeDir) {
    $WorktreeDir = Join-Path (Split-Path -Parent $Root) ((Split-Path -Leaf $Root) + '-worktrees')
}
# worktree は commit から作るので、commit していないものは入らない。先に記録する
$hc = Save-HarnessCommit $Root
if ($hc -eq 'エラー') { Write-Output 'エラー: ハーネスのファイルを commit できませんでした。'; exit 1 }
if ($hc) { Write-Output "注意: $hc" }
$work = @(& git -C $Root status --porcelain --untracked-files=all -- tasks 01_変更前 02_変更後 2>$null)
if ($work.Count -gt 0) {
    & git -C $Root add -A -- tasks 01_変更前 02_変更後 2>&1 | Out-Null
    & git -C $Root commit -q -m "[TASKS] worktree を作る前に、作業中の変更を記録する" 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Output 'エラー: 作業中の変更（tasks、01_変更前、02_変更後）を commit できませんでした。worktree に入らないので、先に直してください。'; exit 1 }
    Write-Output "注意: commit していなかった変更（$($work.Count) 件）を commit しました。worktree はこの commit から作ります。"
}
# 手で消した worktree の記録を片付ける（残っていると、同じ場所に作れない）
& git -C $Root worktree prune 2>&1 | Out-Null
$tasksRepoPath = ConvertTo-RepoPath $Path $Root
$created = @()
$failed = @()
foreach ($id in $waves[$Wave - 1].Tasks) {
    $branch = "task/$id"
    $dir = Get-TaskWorktreePath $Root $id
    $existingBranch = Get-TaskCommit $Root $id
    if ($dir) {
        $current = Get-CurrentBranch $dir
        if ($current -ne $branch) {
            $failed += "注意: $id の登録済み worktree のブランチを確認してください：$dir"
            continue
        }
    } else {
        $dir = Join-Path $WorktreeDir $id
        if (Test-Path -LiteralPath $dir) {
            $failed += "注意: $id の worktree の場所が既に使われています：$dir"
            continue
        }
        if ($existingBranch) { & git -C $Root worktree add $dir $branch 2>&1 | Out-Null }
        else { & git -C $Root worktree add -b $branch $dir $release 2>&1 | Out-Null }
        if ($LASTEXITCODE -ne 0) {
            $failed += "注意: worktree を作れませんでした：$id（$dir）"
            continue
        }
    }
    try {
        if ($existingBranch) { Update-TaskWorktreeForDesign -Root $Root -Task $byId[$id] -TasksPath $Path -Release $release }
        else { Write-TaskWorktreeInfo -Root $Root -Worktree $dir -Task $byId[$id] -TasksPath $Path -Release $release }
        $created += [pscustomobject]@{ Task = $id; Branch = $branch; Dir = $dir }
    } catch { $failed += "注意: $id の worktree の設定を書けませんでした：$($_.Exception.Message)" }
}

# 状態を「実装中」にする
if ($created.Count -gt 0) {
    $text = Read-Utf8File $Path
    foreach ($c in $created) { $text = Set-TaskStatusText -Text $text -TaskId $c.Task -Status '実装中' }
    Write-Utf8File $Path $text
    if (-not $NoCommit) {
        $ids = ($created | ForEach-Object { $_.Task }) -join ', '
        & git -C $Root commit -q -m "[TASKS] $ids を実装中にする" -- $tasksRepoPath
        if ($LASTEXITCODE -ne 0) { Write-Output '状態の commit に失敗しました。'; exit 1 }
    }
}

if ($AsJson) { ConvertTo-Json -InputObject @($created) -Depth 4 }
else { foreach ($c in $created) { Write-Output ("作成: {0}  {1}  {2}" -f $c.Task, $c.Branch, $c.Dir) } }
foreach ($notice in $failed) {
    if ($AsJson) { [Console]::Error.WriteLine($notice) } else { Write-Output $notice }
}
if ($failed.Count -gt 0) { exit 1 }
exit 0
