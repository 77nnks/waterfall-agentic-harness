<#
.SYNOPSIS
  Git の pre-commit フック本体。人のcommitにもエージェントのcommitにも効く。

.DESCRIPTION
  1. ステージした変更の独自Lintの注意を表示する（止めない）
  2. 追加した行に NGワード（客先名など。.harness/ng-words.txt に1行1語）が含まれていたら止める（客先名を commit に残さないため。ここだけは止める）
#>
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../lib/Harness.psm1') -Force
Set-Utf8Console
$root = Get-RepoRoot
$failed = $false

# 1. 独自Lintルール
$lintOut = & (Join-Path $root 'tools/lint/run-lint.ps1') -Scope Staged -Root $root
if ($LASTEXITCODE -ne 0) {
    $lintOut | ForEach-Object { Write-Output $_ }
    Write-Output 'pre-commit: 注意: 独自Lintの注意があります（commit は止めません）。'
}

# 2. NGワード
$ngFile = Get-HarnessSettingFile $root 'ng-words.txt'   # タスクの worktree では元のリポジトリのもの
if (Test-Path -LiteralPath $ngFile) {
    $words = @(Get-TextLines (Read-Utf8File $ngFile) | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' -and -not $_.StartsWith('#') })
    if ($words.Count -gt 0) {
        $file = $null
        foreach ($l in (& git -C $root diff --cached --no-color -U0)) {
            if ($l -match '^\+\+\+ b/(.+)$') { $file = $Matches[1]; continue }
            if ($l -notmatch '^\+') { continue }
            foreach ($w in $words) {
                if ($l.IndexOf($w, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    # NGワード自体は表示しない（ログに残さないため）
                    Write-Output "pre-commit: $file に NGワード（.harness/ng-words.txt の $([array]::IndexOf($words, $w) + 1) 行目）が含まれています。"
                    $failed = $true
                }
            }
        }
    }
}

if ($failed) { exit 1 }
exit 0
