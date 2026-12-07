<#
.SYNOPSIS
  既存システムのソースの場所を、このリポジトリの .harness/config.json に登録する。
  ハーネスのリポジトリで実行すると既定の場所（新しい案件にコピーされる）、案件のリポジトリで実行すると、その案件で使う場所になる。
  言語（-Lang）を省くと、同じ名前のシステムの言語を引き継ぐ。

.DESCRIPTION
  影響調査（planner）は、ここに登録したフォルダのソース全体を読んで、対象ファイルを決める。
  copy-sources.ps1 は、ここから 01_変更前 / 02_変更後 にファイルをコピーする。
  登録したフォルダへの書き込みは、フックで止める（既存システムは読むだけ）。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/add-system.ps1 -Name EC -Path C:\src\product\EC -Lang cpp
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/add-system.ps1 -Name UI -Path D:\repos\product-ui -Lang csharp
  .harness/config.json を直接書いてもよい（templates/harness-config.json）。フォルダがまだなくても登録できる（注意だけ出す）。
#>
param(
    [Parameter(Mandatory)][string]$Name,
    [Parameter(Mandatory)][string]$Path,
    [ValidateSet('', 'cpp', 'c', 'csharp', 'other')][string]$Lang = '',
    [string]$Root
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }

if ($Name -notmatch '^[A-Za-z0-9_-]+$') { Write-Output 'エラー: システム名は英数字、_、- にしてください（例：EC、UI）。'; exit 1 }
if (Test-Path -LiteralPath $Path -PathType Container) { $full = [System.IO.Path]::GetFullPath((Resolve-Path -LiteralPath $Path).ProviderPath) }
else { Write-Output "注意: フォルダがまだありません：$Path（登録はします）"; $full = [System.IO.Path]::GetFullPath($Path) }
if (Test-IsUnderPath $full $Root) { Write-Output 'エラー: 案件のリポジトリの中は登録できません。既存システムのフォルダを指定してください。'; exit 1 }

$r = Set-SystemConfig -Root $Root -Name $Name -Path $full -Lang $Lang
Write-Output ("システム {0} を登録しました：{1}{2}" -f $r.Name, $r.Path, $(if ($r.Lang) { "（$($r.Lang)）" } else { '' }))
exit 0
