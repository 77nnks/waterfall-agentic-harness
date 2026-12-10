<#
.SYNOPSIS
  設計の承認（ゲート1）：設計項目を承認し、承認したときの内容のハッシュを設計書に書いて commit する。人だけが実行する。

.DESCRIPTION
  仕様が出そろう前でも、承認した設計項目から影響調査・タスク分解・実装に進められる。
    -Items DD-001,DD-002 : 指定した設計項目を承認する（section に data-status="承認済み" と data-approved="<ハッシュ>" を書く）
    -All                 : すべての設計項目を承認し、meta の status も「承認済み」にする
  承認したあとで設計項目の中身を変えると「変更あり」になり、未承認として扱われる。
  その項目のタスクは「要確認」になり（tools/sync-design.ps1）、承認し直してから planner が見直す。
  設計書の書き方の注意（tools/check-design.ps1）があれば表示するが、承認は止めない。人が実行する。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/approve-design.ps1 -Path docs/design/P-2026-07.html -Items DD-001,DD-002
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/approve-design.ps1 -Path docs/design/P-2026-07.html -All
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string[]]$Items = @(),
    [switch]$All,
    [switch]$NoCommit,
    [string]$Root
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
$full = [System.IO.Path]::GetFullPath($Path)
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent $full) }
if (Test-OtherOrchestrator $Root) { Write-Output "エラー: まとめ役（/harness-run）が動いています。同じリポジトリで commit やブランチの切り替えが重なると壊れるので、終わってからもう一度使ってください（動いていないのに出るときは .harness/run-project.lock を消す）。"; exit 1 }
if (-not (Test-Path -LiteralPath $full)) { Write-Output "エラー: $Path がありません。"; exit 1 }
$Items = @($Items | ForEach-Object { $_ -split '[,、\s]+' } | Where-Object { $_ })
if (-not $All -and $Items.Count -eq 0) { Write-Output 'エラー: -Items（承認する設計項目ID）か -All を指定してください。'; exit 1 }

$chk = @(& (Join-Path $PSScriptRoot 'check-design.ps1') -Path $full)
if ($LASTEXITCODE -ne 0) { foreach ($l in @($chk | Where-Object { $_ -match '^エラー' })) { Write-Output ("注意: " + ($l -replace '^エラー:\s*', '')) }; Write-Output '注意: 設計書の書き方に注意があります（承認はします）。' }

$info = Get-DesignInfo $full
$ids = @($info.Sections | Where-Object { $_.Id } | ForEach-Object { $_.Id })
$target = $(if ($All) { $ids } else { $Items })
# 設計書全体だけを承認していた（meta の status だけで、項目の承認の記録がない）設計書は、項目ごとの承認に移す。
#   そのままだと、1項目を承認した時点で、ほかの項目が未承認の扱いに変わってしまうため、承認済みだった項目もいまの内容で記録する
$legacy = ($info.Status -eq '承認済み' -and -not @($info.Sections | Where-Object { $_.ApprovedHash }).Count)
if ($legacy -and -not $All) {
    $target = $ids
    Write-Output '設計書全体の承認（meta の status）を、項目ごとの承認に移します。すべての項目を、いまの内容で承認済みとして記録します。'
}
$unknown = @($target | Where-Object { $ids -notcontains $_ })
if ($unknown.Count -gt 0) { Write-Output "エラー: 設計書にない設計項目です：$($unknown -join ', ')"; exit 1 }

$text = Read-Utf8File $full
$nl = $(if ($text.Contains("`r`n")) { "`r`n" } else { "`n" })
$lines = [System.Collections.ArrayList]@($text -split '\r?\n')
$done = @()
foreach ($s in $info.Sections) {
    if (-not $s.Id -or $target -notcontains $s.Id) { continue }
    $idx = $s.Line - 1
    $tag = $lines[$idx]
    $tag = [regex]::Replace($tag, '\s+data-(status|approved)\s*=\s*"[^"]*"', '')
    $tag = [regex]::Replace($tag, '<section\b', ('<section data-status="承認済み" data-approved="' + $s.Hash + '"'), 1)
    # id を先頭に置く（読みやすさのため）
    $tag = [regex]::Replace($tag, '<section data-status="承認済み" data-approved="([^"]+)"(.*?)\s+id\s*=\s*"([^"]+)"', '<section id="$3"$2 data-status="承認済み" data-approved="$1"', 1)
    $lines[$idx] = $tag
    $was = $(if ($s.Approval -eq '変更あり') { '（変更を承認し直した）' } else { '' })
    $done += "$($s.Id)$was"
}
$out = ($lines -join $nl)
if ($All) { $out = [regex]::Replace($out, '(<meta\s+name\s*=\s*"status"\s+content\s*=\s*")[^"]*(")', '${1}承認済み$2', 1) }
Write-Utf8File $full $out
Write-Output ("承認しました：{0}" -f ($done -join '、'))
if (-not $NoCommit) {
    $rel = (ConvertTo-RepoPath $full $Root)
    & git -C $Root add -- $rel 2>&1 | Out-Null
    & git -C $Root commit -q -m ("[DOCS] 設計項目を承認する（{0}）" -f (($target | Select-Object -First 8) -join ', ')) -- $rel 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Output '注意: commit に失敗しました。設計書を確認して commit してください。' }
}
exit 0
