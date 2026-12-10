<#
.SYNOPSIS
  設計の変更をタスクに反映する。承認後に変わった設計項目のタスクを「要確認」にし、見直したタスクを元に戻す。

.DESCRIPTION
  タスクには、計画したときの設計項目の内容（ハッシュ）を「- 設計の確認: DD-001@<ハッシュ>」として残す。
    （引数なし）   : 変わった設計項目と、影響を受けるタスクを表示するだけ
    -Mark         : 次のように書き換えて commit する（まとめ役が最初に実行する。planner も実行してよい）
                    ・まだ「設計の確認」がなく、設計項目が承認済みのタスク：今の内容を記録する
                    ・記録した内容から設計項目が変わった（または承認し直す前の）タスク：「要確認」にし、元の状態を残す。
                      完了していないタスクの、古い設計で書かれたレビュー結果（tasks/reviews/<タスクID>.md）は消す（見直したあとで、もう一度レビューする）
    -Confirm T-001: 見直しが終わったタスクの「設計の確認」を今の内容にし、「要確認」なら元の状態に戻す
                    （planner が設計の変更に合わせてタスクと対象ファイルの一覧を直したあとで実行する。
                      設計項目が tools/approve-design.ps1 で承認し直されていないと、終えられない）
  完了したタスクに追加の修正が必要なときは、元のタスクを戻したうえで、追加修正のタスクを新しく作る。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/sync-design.ps1 -Path tasks/P-2026-07.md -Mark
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/sync-design.ps1 -Path tasks/P-2026-07.md -Confirm T-001,T-003
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [switch]$Mark,
    [string[]]$Confirm = @(),
    [switch]$NoCommit,
    [string]$Root
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }
$Confirm = @($Confirm | ForEach-Object { $_ -split '[,、\s]+' } | Where-Object { $_ })

$parsed = Get-TaskList $Path
$designRel = $parsed.Meta['design']
if (-not $designRel -or -not (Test-Path -LiteralPath (Join-Path $Root $designRel))) { Write-Output "エラー: 設計書 $designRel がありません。"; exit 1 }
$approvals = Get-DesignApprovals (Join-Path $Root $designRel)

$release = Get-ReleaseBranch $parsed.Meta['project']
$changedItems = @($approvals.Values | Where-Object { $_.Approval -eq '変更あり' } | ForEach-Object { $_.Id } | Sort-Object)
$text = Read-Utf8File $Path
$write = ($Mark -or $Confirm.Count -gt 0)
$stamped = @(); $marked = @(); $confirmed = @(); $affected = @(); $errors = @(); $staleReviews = @()
foreach ($t in $parsed.Tasks) {
    $ids = @($t.DesignIds | Where-Object { $approvals.ContainsKey($_) })
    $allApproved = (@($ids | Where-Object { $approvals[$_].Approval -ne '承認済み' }).Count -eq 0) -and $ids.Count -gt 0
    # 見直しを終えるには、人が承認した内容の記録（data-approved）が必要（meta だけの承認では、変更後の承認し直しが分からない）
    $reApproved = $allApproved -and (@($ids | Where-Object { -not $approvals[$_].ApprovedHash }).Count -eq 0)
    $expected = (@($ids | ForEach-Object { "$_@$($approvals[$_].Hash)" }) -join ', ')
    if ($Confirm -contains $t.Id) {
        if (-not $reApproved) { $errors += "$($t.Id) の設計項目に、承認されていない（または承認後に変わった）ものがあります。人が /harness-approve で承認し直してから確認してください"; continue }
        if ($t.Status -ne '完了' -and $t.PrevStatus -ne '完了') {
            try { Update-TaskWorktreeForDesign -Root $Root -Task $t -TasksPath $Path -Release $release }
            catch { $errors += "$($t.Id)：$($_.Exception.Message)"; continue }
        }
        $text = Set-TaskFieldText -Text $text -TaskId $t.Id -Field '設計の確認' -Value $expected
        if ($t.Status -eq '要確認') {
            $back = $(if ($t.PrevStatus) { $t.PrevStatus } else { '未着手' })
            $text = Set-TaskStatusText -Text $text -TaskId $t.Id -Status $back
            $text = Set-TaskFieldText -Text $text -TaskId $t.Id -Field '確認前の状態' -Value ''
            $confirmed += "$($t.Id)（$back に戻す）"
        } else { $confirmed += $t.Id }
        continue
    }
    if (-not $t.DesignStamp) {
        if ($allApproved) { $text = Set-TaskFieldText -Text $text -TaskId $t.Id -Field '設計の確認' -Value $expected; $stamped += $t.Id }
        continue
    }
    if ($t.DesignStamp -ne $expected -or -not $allApproved) {
        $affected += $t.Id
        if ($t.Status -ne '要確認') {
            $text = Set-TaskFieldText -Text $text -TaskId $t.Id -Field '確認前の状態' -Value $t.Status
            $text = Set-TaskStatusText -Text $text -TaskId $t.Id -Status '要確認'
            $marked += "$($t.Id)（$($t.Status) から）"
            $rv = Join-Path $Root "tasks/reviews/$($t.Id).md"
            # 完了したタスクは統合済み（追加の修正は新しいタスクで行う）なので、レビュー結果は残す
            if ($write -and $t.Status -ne '完了' -and (Test-Path -LiteralPath $rv)) { Remove-Item -LiteralPath $rv -Force; $staleReviews += "tasks/reviews/$($t.Id).md" }
        }
    }
}
foreach ($c in $Confirm) { if (-not @($parsed.Tasks | Where-Object { $_.Id -eq $c })) { $errors += "タスク $c がありません" } }

if ($changedItems.Count -gt 0) { Write-Output "承認後に変わった設計項目（承認し直すまで未承認）：$($changedItems -join ', ')" }
if ($affected.Count -gt 0) { Write-Output "設計の変更を見直すタスク：$($affected -join ', ')" }
foreach ($e in $errors) { Write-Output "エラー: $e" }
if (-not $write) {
    if ($affected.Count -eq 0 -and $changedItems.Count -eq 0) { Write-Output '設計の変更はありません。' }
    if ($errors.Count -gt 0) { exit 1 }
    exit 0
}
if ($stamped.Count -gt 0) { Write-Output "設計の確認を記録：$($stamped -join ', ')" }
if ($marked.Count -gt 0) { Write-Output "要確認にした：$($marked -join ', ')" }
if ($confirmed.Count -gt 0) { Write-Output "見直しを終えた：$($confirmed -join ', ')" }
if (($stamped.Count + $marked.Count + $confirmed.Count) -gt 0) {
    Write-Utf8File $Path $text
    if (-not $NoCommit) {
        $rp = ConvertTo-RepoPath $Path $Root
        $what = @()
        if ($marked.Count -gt 0) { $what += "要確認 $(@($marked | ForEach-Object { ($_ -split '（')[0] }) -join ', ')" }
        if ($confirmed.Count -gt 0) { $what += "見直し済み $(@($confirmed | ForEach-Object { ($_ -split '（')[0] }) -join ', ')" }
        if ($stamped.Count -gt 0) { $what += "設計の確認を記録" }
        $paths = @($rp) + $staleReviews
        & git -C $Root add -A -- @($paths) 2>&1 | Out-Null
        & git -C $Root commit -q -m ("[TASKS] 設計の変更を反映する（{0}）" -f ($what -join '、')) -- @($paths) 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Output '注意: commit に失敗しました。' }
    }
}
if ($errors.Count -gt 0) { exit 1 }
exit 0
