<#
.SYNOPSIS
  planner が下書きしたチームの地図を、人が確認したあとで汎用ナレッジに反映する。

.DESCRIPTION
  下書きは knowledge/inbox/ に置く（planner が書く）。
    *.json : チームの担当範囲の地図 → 汎用ナレッジの team/scope.json（形式は templates/team-scope.json）
    *.md   : 機能の索引             → 汎用ナレッジの team/features.md（形式は templates/team-features.md）
  形式をチェックしてから置き換え、汎用ナレッジのリポジトリに commit する。
  そのあと、このリポジトリの .github/instructions/team.instructions.md を作り直す（tools/build-team-instructions.ps1）。
  人だけが実行する（エージェントはフックで止められる）。範囲を狭める変更は見落としにつながるので、差分をよく確認すること。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/apply-team-profile.ps1 -Path knowledge/inbox/team-scope-draft.json
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Root
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }
$shared = Get-SharedKnowledgeDir $Root
if (-not $shared) { Write-Output 'エラー: 汎用ナレッジが設定されていません（tools/init-shared-knowledge.ps1）。'; exit 1 }
if (-not (Test-Path -LiteralPath $Path)) { Write-Output "エラー: $Path がありません。"; exit 1 }
$text = Read-Utf8File $Path
$ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()

if ($ext -eq '.json') {
    try { $j = $text | ConvertFrom-Json } catch { Write-Output "エラー: JSON として読めません：$($_.Exception.Message)"; exit 1 }
    $errs = @()
    if (-not $j.team) { $errs += 'team（チーム名）がありません' }
    foreach ($k in @('own', 'others', 'exclude')) { if ($null -eq $j.$k) { $errs += "$k がありません（なければ空の配列 [] にする）" } }
    foreach ($o in @($j.others)) { if ($o -and (-not $o.team -or $null -eq $o.paths)) { $errs += 'others の各要素には team と paths が必要です' } }
    $sysNames = @((Get-SystemRoots $Root).Keys)
    foreach ($p in @(@($j.own) + @($j.exclude) + @(@($j.others) | ForEach-Object { if ($_) { @($_.paths) } }))) {
        if (-not $p) { continue }
        $m = [regex]::Match([string]$p, '^([^/\\*?]+)/')
        if (-not $m.Success) { $errs += "パターン「$p」は「システム名/…」で始めてください"; continue }
        if ($sysNames.Count -gt 0 -and $sysNames -notcontains $m.Groups[1].Value) { $errs += "パターン「$p」のシステム名 $($m.Groups[1].Value) が登録されていません（登録済み：$($sysNames -join '、')）。「システム名/…」で始めてください" }
    }
    if ($errs.Count -gt 0) { foreach ($e in $errs) { Write-Output "エラー: $e" }; exit 1 }
    $dest = 'team/scope.json'
} elseif ($ext -eq '.md') {
    if ($text -notmatch '(?m)^\|\s*機能\s*\|') { Write-Output 'エラー: 機能の索引の表（| 機能 | キーワード | 入口 | 関連ファイル | 根拠 |）がありません。'; exit 1 }
    $dest = 'team/features.md'
} else { Write-Output 'エラー: .json（担当範囲の地図）か .md（機能の索引）を指定してください。'; exit 1 }

$destFull = Join-Path $shared $dest
New-Item -ItemType Directory -Path (Split-Path -Parent $destFull) -Force | Out-Null
$existed = Test-Path -LiteralPath $destFull
Write-Utf8File $destFull $text
& git -C $shared add -- $dest 2>&1 | Out-Null
$stat = @(& git -C $shared diff --cached --stat -- $dest)
& git -C $shared commit -q -m "[KNOWLEDGE] チームの地図を更新する（$dest）" 2>&1 | Out-Null
Write-Output ("汎用ナレッジの {0} を{1}しました。{2}" -f $dest, $(if ($existed) { '更新' } else { '作成' }), ($stat -join ' '))
& (Join-Path $PSScriptRoot 'build-team-instructions.ps1') -Root $Root | ForEach-Object { Write-Output $_ }
exit 0
