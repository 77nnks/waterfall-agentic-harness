<#
.SYNOPSIS
  独自Lintルール（lint/rules/*.yaml と汎用ナレッジの lint/rules/）を実行し、違反を報告する。

.DESCRIPTION
  対象範囲を -Scope で切り替える。
    Files   : -Files で指定したファイル（編集直後のフックから使う）
    Changed : HEAD からの変更ファイル（未追跡を含む）
    Staged  : ステージ済みのファイル（commit 前フックから使う）
    Range   : -BaseRef から HEAD までに変更されたファイル（統合スクリプトから使う）
    Branch  : -BaseRef から作業ツリーまでに変更されたファイル（commit していない変更も含む。タスクの worktree で使う）
    All     : リポジトリ内のすべての対象ファイル
    BeforeAfter : 02_変更後 のうち、01_変更前 と比べて変わった行（案件全体の変更。完了確認から使う）
  01_変更前 は既存システムのコピーなので、常に対象外。

  ルールは、案件の lint/rules/ と、汎用ナレッジ（.harness/config.json の sharedKnowledge）の lint/rules/ の両方を使う。

  scope が new-code-only のルールは、Changed / Staged では追加された行だけを見る。
  02_変更後 のファイルは 01_変更前 から変わった行だけを見るので、既存コードの違反は報告しない（ベースラインは使わない）。
  抑制コメントは「lint-ignore L-xxx: 理由」の形で、違反行かその直前の行に書く。理由がなければ違反になる。

  severity が error の新しい違反があれば終了コード 1。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint/run-lint.ps1 -Scope Staged
.EXAMPLE
  # 案件全体（01_変更前 から変わった行）をチェックする
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint/run-lint.ps1 -Scope BeforeAfter
#>
param(
    [ValidateSet('Files', 'Changed', 'Staged', 'Range', 'Branch', 'All', 'BeforeAfter')][string]$Scope = 'Changed',
    [string]$BaseRef,
    [string[]]$Files = @(),
    [string]$Root,
    [string]$RulesDir,
    [switch]$AsJson
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }
$ruleDirs = @()
if ($RulesDir) { $ruleDirs = @($RulesDir) }
else { foreach ($k in (Get-KnowledgeRoots $Root)) { $ruleDirs += (Join-Path $k.LintDir 'rules') } }

$rules = @()
foreach ($d in $ruleDirs) { foreach ($x in (Get-LintRules $d)) { $rules += $x } }
$seenRule = @{}
foreach ($r in $rules) {
    if ($seenRule.ContainsKey($r.Id)) { Write-Output "エラー: ルールIDが重複しています：$($r.Id)（$($seenRule[$r.Id]) と $($r.File)）"; exit 1 }
    $seenRule[$r.Id] = $r.File
}
foreach ($r in $rules) {
    if (-not $r.Id -or -not $r.Pattern -or -not $r.Lang) { Write-Output "エラー: ルール定義が不完全です：$($r.File)"; exit 1 }
}

# ---------------------------------------------------------------- 対象ファイル
$targets = @()   # @{ RepoPath; FullPath; Added (hashtable or $null) }
# 対象外：ルールの検出テストと、lint/exclude.txt に書いたパス（前方一致、1行に1つ）
$excludes = @('lint/tests/', ((Get-BeforeDir) + '/'))
$excludeFile = Join-Path $Root 'lint/exclude.txt'
if (Test-Path -LiteralPath $excludeFile) {
    foreach ($l in (Get-TextLines (Read-Utf8File $excludeFile))) {
        $t = $l.Trim()
        if ($t -ne '' -and -not $t.StartsWith('#')) { $excludes += ($t -replace '\\', '/') }
    }
}
function Add-Target {
    param([string]$RepoPath, $Added)
    foreach ($e in $excludes) { if ((Get-PathKey $RepoPath).StartsWith((Get-PathKey $e))) { return } }
    $full = Join-Path $Root $RepoPath
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { return }
    if ($Scope -ne 'All') {
        # 02_変更後 のファイルは、01_変更前 から変わった行だけを見る
        $lim = Limit-ToBeforeAfter -Root $Root -RepoPath $RepoPath -Added $Added
        if ($lim.Skip) { return }
        $Added = $lim.Added
    }
    $script:targets += [pscustomobject]@{ RepoPath = $RepoPath; FullPath = $full; Added = $Added }
}

switch ($Scope) {
    'Files' {
        foreach ($f in $Files) { $rp = ConvertTo-RepoPath $f $Root; if ($rp) { Add-Target $rp $null } }
    }
    'All' {
        foreach ($rp in (& git -C $Root ls-files)) { Add-Target $rp $null }
    }
    'Staged' {
        foreach ($l in (& git -C $Root diff --cached --name-status --diff-filter=ACMR)) {
            $parts = $l -split "`t"
            $rp = $parts[$parts.Count - 1]
            $added = $(if ($parts[0] -eq 'A') { $null } else { Get-AddedLines -Root $Root -RepoPath $rp -Staged })
            Add-Target $rp $added
        }
    }
    'Range' {
        if (-not $BaseRef) { Write-Output 'エラー: -Scope Range には -BaseRef が必要です'; exit 1 }
        foreach ($l in (& git -C $Root diff --name-status --diff-filter=ACMR $BaseRef HEAD)) {
            $parts = $l -split "`t"
            $rp = $parts[$parts.Count - 1]
            $added = $(if ($parts[0] -eq 'A') { $null } else { Get-AddedLines -Root $Root -RepoPath $rp -BaseRef $BaseRef })
            Add-Target $rp $added
        }
    }
    'BeforeAfter' {
        $ct = Get-BeforeAfterTargets -Root $Root
        foreach ($rp in $ct.Keys) { Add-Target $rp $ct[$rp] }
    }
    'Branch' {
        if (-not $BaseRef) { Write-Output 'エラー: -Scope Branch には -BaseRef が必要です'; exit 1 }
        $ct = Get-ChangedTargets -Root $Root -Scope Branch -BaseRef $BaseRef
        foreach ($rp in $ct.Keys) { Add-Target $rp $ct[$rp] }
    }
    'Changed' {
        foreach ($l in (& git -C $Root diff HEAD --name-status --diff-filter=ACMR)) {
            $parts = $l -split "`t"
            $rp = $parts[$parts.Count - 1]
            $added = $(if ($parts[0] -eq 'A') { $null } else { Get-AddedLines -Root $Root -RepoPath $rp })
            Add-Target $rp $added
        }
        foreach ($rp in (& git -C $Root ls-files --others --exclude-standard)) { Add-Target $rp $null }
    }
}

# ---------------------------------------------------------------- 実行
$all = @()
foreach ($t in $targets) {
    $all += Invoke-LintRules -Rules $rules -FullPath $t.FullPath -RepoPath $t.RepoPath -AddedLines $t.Added
}

$new = @($all)
$errorCount = @($new | Where-Object { $_.Severity -eq 'error' }).Count

if ($AsJson) {
    [pscustomobject]@{
        ok         = ($errorCount -eq 0)
        files      = $targets.Count
        violations = @($new | ForEach-Object { [pscustomobject]@{ rule = $_.Rule; severity = $_.Severity; path = $_.Path; line = $_.Line; message = $_.Message } })
    } | ConvertTo-Json -Depth 4
} else {
    foreach ($v in $new) { Write-Output ("{0}:{1}: [{2}] {3}（{4}）" -f $v.Path, $v.Line, $v.Rule, $v.Message, $v.Severity) }
    Write-Output ("{0} ファイル、違反 {1} 件（error {2} 件）" -f $targets.Count, $new.Count, $errorCount)
}
if ($errorCount -gt 0) { exit 1 }
exit 0
