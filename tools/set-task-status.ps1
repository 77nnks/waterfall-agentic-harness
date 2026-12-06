<#
.SYNOPSIS
  タスクの状態（未着手 / 実装中 / 保留 / 完了）を書き換えて commit する。

.DESCRIPTION
  通常は schedule-tasks.ps1（実装中にする）と integrate-tasks.ps1（完了にする）が自動で書き換える。
  このスクリプトは、エスカレーションで「保留」にするときや、人が状態を直すときに使う。
  統合ブランチ（release/<案件ID>）の作業ツリーで実行する。
  「保留」「完了」にするときは、タスクの worktree にある試行の記録を tasks/metrics/<案件ID>.csv に追加する。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/set-task-status.ps1 -Path tasks/P-2026-07.md -Task T-003 -Status 保留
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][string[]]$Task,
    [Parameter(Mandatory)][string]$Status,
    [string]$Root,
    [switch]$NoCommit
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }

$statuses = Get-TaskStatuses
if ($statuses -notcontains $Status) { Write-Output "エラー: 状態は次のどれかにしてください：$($statuses -join ' / ')"; exit 1 }

$ids = @()
foreach ($t in $Task) { foreach ($x in ($t -split ',')) { if ($x.Trim()) { $ids += $x.Trim() } } }
$text = Read-Utf8File $Path
foreach ($id in $ids) {
    try { $text = Set-TaskStatusText -Text $text -TaskId $id -Status $Status }
    catch { Write-Output "エラー: $($_.Exception.Message)"; exit 1 }
}
Write-Utf8File $Path $text
Write-Output ("{0} を「{1}」にしました。" -f ($ids -join ', '), $Status)

$rp = ConvertTo-RepoPath $Path $Root
$commitList = @($rp)
if ($Status -eq '保留' -or $Status -eq '完了') {
    $projectId = (Read-Frontmatter (Read-Utf8File $Path)).Meta['project']
    foreach ($id in $ids) {
        $csv = Add-TaskMetricsRow -Root $Root -ProjectId $projectId -TaskId $id -Status $Status
        if ($csv -and ($commitList -notcontains $csv)) { $commitList += $csv }
    }
}

if (-not $NoCommit) {
    & git -C $Root add -- @commitList
    & git -C $Root commit -q -m ("[TASKS] {0} を{1}にする" -f ($ids -join ', '), $Status) -- @commitList
    if ($LASTEXITCODE -ne 0) { Write-Output 'commit に失敗しました。'; exit 1 }
}
exit 0
