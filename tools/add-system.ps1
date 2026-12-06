<#
.SYNOPSIS
  既存システムのソースの場所を、このPCの .harness/config.json に登録する。

.DESCRIPTION
  影響調査（planner）は、ここに登録したフォルダのソース全体を読んで、対象ファイルを決める。
  copy-sources.ps1 は、ここから 01_変更前 / 02_変更後 にファイルをコピーする。
  登録したフォルダへの書き込みは、フックで止める（既存システムは読むだけ）。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/add-system.ps1 -Name EC -Path C:\src\product\EC
#>
param(
    [Parameter(Mandatory)][string]$Name,
    [Parameter(Mandatory)][string]$Path,
    [string]$Root
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }

if ($Name -notmatch '^[A-Za-z0-9_-]+$') { Write-Output 'エラー: システム名は英数字、_、- にしてください（例：EC、UI）。'; exit 1 }
if (-not (Test-Path -LiteralPath $Path -PathType Container)) { Write-Output "エラー: フォルダがありません：$Path"; exit 1 }
$full = [System.IO.Path]::GetFullPath((Resolve-Path -LiteralPath $Path).ProviderPath)
if (Test-IsUnderPath $full $Root) { Write-Output 'エラー: 案件のリポジトリの中は登録できません。既存システムのフォルダを指定してください。'; exit 1 }

$cfgFile = Join-Path $Root '.harness/config.json'
$cfg = [ordered]@{}
if (Test-Path -LiteralPath $cfgFile) {
    $cur = (Read-Utf8File $cfgFile) | ConvertFrom-Json
    foreach ($p in $cur.PSObject.Properties) { $cfg[$p.Name] = $p.Value }
}
$systems = [ordered]@{}
if ($cfg.Contains('systems') -and $cfg['systems']) { foreach ($p in $cfg['systems'].PSObject.Properties) { $systems[$p.Name] = $p.Value } }
$systems[$Name] = ($full -replace '\\', '/')
$cfg['systems'] = [pscustomobject]$systems
Write-Utf8File $cfgFile (([pscustomobject]$cfg) | ConvertTo-Json -Depth 5)
Write-Output "システム $Name を登録しました：$($systems[$Name])"
exit 0
