<#
.SYNOPSIS
  Git の pre-commit フック本体。人のcommitにもエージェントのcommitにも効く。

.DESCRIPTION
  ステージした変更の独自Lintの注意を表示する（止めない。commit は止めない）
#>
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../lib/Harness.psm1') -Force
Set-Utf8Console
$root = Get-RepoRoot

# 1. 独自Lintルール
$lintOut = @(& (Join-Path $root 'tools/lint/run-lint.ps1') -Scope Staged -Root $root)
if ($LASTEXITCODE -ne 0 -or @($lintOut -match ':\d+: \[').Count -gt 0) {
    $lintOut | ForEach-Object { Write-Output $_ }
    Write-Output 'pre-commit: 注意: 独自Lintの注意があります（commit は止めません）。'
}

exit 0
