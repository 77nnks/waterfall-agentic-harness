<#
.SYNOPSIS
  Git の commit-msg フック本体。commitメッセージの形式と、ナレッジ本体への変更を確認し、注意を表示する（止めない）。

.DESCRIPTION
  1. 件名の先頭が次のどれかであること
       [T-001]      タスクの実装（本文に「Refs: 設計項目ID」が必要）
       [KNOWLEDGE]  ナレッジの取り込み
       [TASKS]      タスクの状態の変更（schedule-tasks / integrate-tasks / set-task-status が付ける）
       [HARNESS]    ハーネス自体の変更
       [DOCS]       ドキュメントの変更
     マージ（Merge ...）とリバート（Revert ...）は対象外
  2. knowledge/findings/、knowledge/cases/、knowledge/rejected.md を変更する commit には、
     「Knowledge-Apply: KP-xxxx」の行が必要（/harness-apply-knowledge で動く tools/apply-knowledge.ps1 -Commit が付ける）
     ハーネスを入れたときの空の雛形（rejected.md の新規追加、.gitkeep）は対象外
#>
param([Parameter(Mandatory)][string]$MessageFile)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../lib/Harness.psm1') -Force
Set-Utf8Console
$root = Get-RepoRoot

$lines = @(Get-TextLines (Read-Utf8File $MessageFile) | Where-Object { -not $_.StartsWith('#') })
$subject = ''
foreach ($l in $lines) { if ($l.Trim() -ne '') { $subject = $l.Trim(); break } }
$body = $lines -join "`n"
$failed = $false

if ($subject -match '^(Merge|Revert) ') { exit 0 }

if ($subject -notmatch '^\[(T-\d+|KNOWLEDGE|TASKS|HARNESS|DOCS)\]\s+\S') {
    Write-Output 'commit-msg: 件名の先頭に [T-001] / [KNOWLEDGE] / [TASKS] / [HARNESS] / [DOCS] のどれかを付けてください。'
    Write-Output "  件名: $subject"
    $failed = $true
} elseif ($subject -match '^\[T-\d+\]' -and $body -notmatch '(?m)^Refs:\s*\S') {
    Write-Output 'commit-msg: タスクの commit には、本文に「Refs: <設計項目ID>」の行が必要です。'
    $failed = $true
}

# ハーネスを入れたときの空の雛形（rejected.md の新規追加、.gitkeep）は対象外
$knowledge = @()
foreach ($l in (& git -C $root diff --cached --name-status --no-renames)) {
    $parts = $l -split "`t"
    $status = $parts[0]; $file = $parts[$parts.Count - 1]
    if (-not ($file -match '^knowledge/(findings|cases)/' -or $file -eq 'knowledge/rejected.md')) { continue }
    if ($status -eq 'A' -and ($file -eq 'knowledge/rejected.md' -or $file -match '/\.gitkeep$')) { continue }
    $knowledge += $file
}
if ($knowledge.Count -gt 0 -and $body -notmatch '(?m)^Knowledge-Apply:\s*KP-\d+') {
    Write-Output 'commit-msg: ナレッジ本体（knowledge/findings、cases、rejected.md）の変更は、Copilot Chat の /harness-apply-knowledge で行ってください。'
    $knowledge | ForEach-Object { Write-Output "  $_" }
    $failed = $true
}

if ($failed) { Write-Output 'commit-msg: 注意だけです（commit は止めません）。' }
exit 0
