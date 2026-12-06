<#
.SYNOPSIS
  修正コメントに入れる担当者の名前を、このPCの .harness/config.json の author に書く。

.DESCRIPTION
  エージェントは修正コメント（lint/change-marker.json の {author}）に、この名前を入れる。
  ハーネスのリポジトリで1回実行しておけば、new-project.ps1 -Dir で作る案件のリポジトリにもコピーされる。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/set-author.ps1 -Name <担当者名>
#>
param(
    [Parameter(Mandatory)][string]$Name,
    [string]$Root
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }
if ($Name.Trim() -eq '' -or $Name -match '\s') { Write-Output 'エラー: 名前は空白を含まない1語にしてください（修正コメントの中で区切りに使うため）。'; exit 1 }
$cfgFile = Join-Path $Root '.harness/config.json'
$cfg = [ordered]@{}
if (Test-Path -LiteralPath $cfgFile) {
    $cur = (Read-Utf8File $cfgFile) | ConvertFrom-Json
    foreach ($p in $cur.PSObject.Properties) { $cfg[$p.Name] = $p.Value }
}
$cfg['author'] = $Name.Trim()
Write-Utf8File $cfgFile (([pscustomobject]$cfg) | ConvertTo-Json -Depth 6)
Write-Output "担当者の名前を書きました：$($cfg['author'])"
exit 0
