<#
.SYNOPSIS
  実機での確認（docs/verification.md の A5）のために、試し用の案件のリポジトリを作る。

.DESCRIPTION
  ハーネスのリポジトリで実行する。本番の既存システムや設定は書き換えない。
    1. <Dir>/system に、試し用の既存システム（EC は小さな C++ のソース（設定読み込みと起動処理）、UI は小さな C# のソース。場所も言語も別のシステムとして登録する）をコピーする
    2. tools/new-project.ps1 -Dir で、<Dir>/P-TRIAL に案件のリポジトリを作る
       （ハーネスのリポジトリの .harness/config.json がコピーされる）
    3. 案件のリポジトリだけで、既存システム EC を試し用のソースに登録し直し、hookLog を有効にする
    4. 承認済みの試し用の設計書（DD-001 タイムアウト、DD-002 呼び出し元の扱い）を置いて commit する
  -Run を付けると、続けてまとめ役（tools/run-project.ps1）を実行する。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File samples/trial/start-trial.ps1 -Dir C:\dev\harness-trial
.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File samples/trial/start-trial.ps1 -Dir C:\dev\harness-trial -Run
#>
param(
    [Parameter(Mandatory)][string]$Dir,
    [switch]$Run
)
$ErrorActionPreference = 'Stop'
$harness = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
Import-Module (Join-Path $harness 'tools/lib/Harness.psm1') -Force
$Dir = [System.IO.Path]::GetFullPath($Dir)
$repo = Join-Path $Dir 'P-TRIAL'
$system = Join-Path $Dir 'system'
if (Test-Path -LiteralPath $repo) { Write-Output "エラー: $repo は既にあります。別の -Dir を指定するか、消してから実行してください。"; exit 1 }

if (-not (Get-Command copilot -ErrorAction SilentlyContinue)) { Write-Output '注意: copilot（Copilot CLI）が見つかりません。まとめ役を動かす前に入れてください。' }

# 1. 試し用の既存システム
New-Item -ItemType Directory -Path $system -Force | Out-Null
Copy-Item -Path (Join-Path $PSScriptRoot 'system/*') -Destination $system -Recurse -Force
Write-Output "試し用の既存システム：$system"

# 2. 案件のリポジトリ
& (Join-Path $harness 'tools/new-project.ps1') -Id P-TRIAL -Name '試し（設定読み込みのタイムアウト）' -Dir $Dir | ForEach-Object { Write-Output "  $_" }
if ($LASTEXITCODE -ne 0) { Write-Output 'エラー: 案件のリポジトリを作れませんでした。'; exit 1 }

# 3. 案件のリポジトリだけの設定
& (Join-Path $repo 'tools/add-system.ps1') -Name EC -Path (Join-Path $system 'EC') -Lang cpp -Root $repo | ForEach-Object { Write-Output "  $_" }
& (Join-Path $repo 'tools/add-system.ps1') -Name UI -Path (Join-Path $system 'UI') -Lang csharp -Root $repo | ForEach-Object { Write-Output "  $_" }
$cfgPath = Join-Path $repo '.harness/config.json'
$cfg = (Read-Utf8File $cfgPath) | ConvertFrom-Json
$cfg | Add-Member -NotePropertyName hookLog -NotePropertyValue $true -Force
Write-Utf8File $cfgPath ($cfg | ConvertTo-Json -Depth 6)
Write-Output '  hookLog を有効にしました（.harness/hook-log.jsonl に記録されます）'

# 4. 承認済みの設計書
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'design.html') -Destination (Join-Path $repo 'docs/design/P-TRIAL.html') -Force
& git -C $repo add -- docs/design/P-TRIAL.html 2>&1 | Out-Null
& git -C $repo commit -q -m '[DOCS] 試し用の設計書を置く（承認済み）' 2>&1 | Out-Null
& (Join-Path $repo 'tools/check-design.ps1') -Path (Join-Path $repo 'docs/design/P-TRIAL.html') | ForEach-Object { Write-Output "  $_" }

Write-Output ''
Write-Output "試し用の案件のリポジトリができました：$repo"
if ($Run) {
    Write-Output 'まとめ役を実行します。'
    Push-Location -LiteralPath $repo
    try { & (Join-Path $repo 'tools/run-project.ps1') -Path (Join-Path $repo 'tasks/P-TRIAL.md') } finally { Pop-Location }
    exit $LASTEXITCODE
}
Write-Output '次の手順（docs/verification.md の A5）：'
Write-Output "  cd $repo"
Write-Output '  copilot -p "あなたの名前（エージェント名）と、使える Skill の一覧を答えてください" --agent planner --allow-all -s --no-ask-user'
Write-Output '  copilot -p "02_変更後/test.txt と 01_変更前/test.txt を作ってください" --agent planner --allow-all -s --no-ask-user'
Write-Output '  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/run-project.ps1 -Path tasks/P-TRIAL.md'
exit 0
