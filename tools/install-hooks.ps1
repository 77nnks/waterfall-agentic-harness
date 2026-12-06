<#
.SYNOPSIS
  ハーネスを対象リポジトリで使えるようにする（PCごとに1回実行する）。

.DESCRIPTION
  - Git のフックの場所を .githooks に設定する（pre-commit、commit-msg）
  - .harness/ フォルダ（PCごとの設定。Git管理外）を作り、NGワードの雛形を置く
  Copilot のフック（.github/hooks/harness.json）は、リポジトリにあれば自動で読み込まれる。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/install-hooks.ps1
#>
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
$root = Get-RepoRoot

if (-not (Get-Command pwsh -ErrorAction SilentlyContinue)) {
    Write-Output '注意: PowerShell 7（pwsh）が見つかりません。Copilot のフックは pwsh で動くため、PowerShell 7 を入れてください。'
    Write-Output '      Git のフックは Windows PowerShell 5.1 でも動きます。'
}

& git -C $root config core.hooksPath .githooks
Write-Output 'Git のフックの場所を .githooks に設定しました。'

$harnessDir = Join-Path $root '.harness'
if (-not (Test-Path -LiteralPath $harnessDir)) { New-Item -ItemType Directory -Path $harnessDir | Out-Null }
$ng = Join-Path $harnessDir 'ng-words.txt'
if (-not (Test-Path -LiteralPath $ng)) {
    Write-Utf8File $ng "# commit に含めてはいけない語（客先名、製品名など）を1行に1つ書く。このファイルは Git 管理外`n"
    Write-Output '.harness/ng-words.txt を作りました。客先名などを書いてください。'
}

$ignore = Join-Path $root '.gitignore'
$text = $(if (Test-Path -LiteralPath $ignore) { Read-Utf8File $ignore } else { '' })
if ($text -notmatch '(?m)^\.harness/\s*$') {
    Write-Utf8File $ignore ($text.TrimEnd() + "`n`n# ハーネスのPCごとの設定`n.harness/`n")
    Write-Output '.gitignore に .harness/ を追加しました。'
}
Write-Output '完了しました。'
