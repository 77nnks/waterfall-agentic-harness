<#
.SYNOPSIS
  案件の影響調査の結果と振り返りを、汎用ナレッジの impact/<案件ID>.md に記録する（次の案件の影響調査で使う）。

.DESCRIPTION
  対象ファイルの一覧（tasks/<案件ID>-files.md）と、01_変更前 / 02_変更後 の比較から、次を記録する。
    - 設計項目（ID と見出し）
    - 対象ファイルごとの結果
        変更あり           : 01_変更前 と 02_変更後 で違う
        変更なし（調べすぎ） : 一覧に「変更」と書いてコピーしたが、変えなかった
        後から追加         : 最初のコピーより後に一覧へ足した（影響調査の見落とし）
        作成済み / 未作成  : 種別「追加」のファイル
    - 他チームへの依頼、調べたが対象外にしたもの（一覧の該当する節をそのまま）
    - 振り返り：一覧のファイル数、変えたファイル数、調べすぎ、後から追加
  汎用ナレッジのリポジトリに commit する。完了確認（check-complete.ps1 -Merge）から呼ばれる。人が直接実行してもよい。
  エージェントは実行しない（フックで止める）。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/record-impact.ps1 -Path tasks/P-2026-07.md
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Root,
    [switch]$NoCommit
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }

$shared = Get-SharedKnowledgeDir $Root
if (-not $shared) { Write-Output '注意: 汎用ナレッジが設定されていないため、影響調査の記録は残しません。'; exit 0 }
$parsed = Get-TaskList $Path
$projectId = $parsed.Meta['project']
$filesPath = Join-Path $Root "tasks/$projectId-files.md"
if (-not (Test-Path -LiteralPath $filesPath)) { Write-Output "注意: 対象ファイルの一覧（tasks/$projectId-files.md）がないため、影響調査の記録は残しません。"; exit 0 }
$list = Get-TargetFileList $filesPath
$before = Get-BeforeDir
$after = Get-AfterDir

# 設計項目
$designLines = @()
$designRel = $parsed.Meta['design']
if ($designRel -and (Test-Path -LiteralPath (Join-Path $Root $designRel))) {
    foreach ($s in (Get-DesignInfo (Join-Path $Root $designRel)).Sections) { if ($s.Id) { $designLines += "- $($s.Heading)" } }
}

# コピーした日時（最初のコピーより5分以上あとにコピーしたものは「後から追加」）
$copiedAt = @{}
$logPath = Join-Path $Root "$before/コピー記録.csv"
if (Test-Path -LiteralPath $logPath) {
    foreach ($l in @(Get-TextLines (Read-Utf8File $logPath) | Select-Object -Skip 1)) {
        $m = [regex]::Match($l, '^"([^"]+)","[^"]*",[^,]*,[^,]*,(\S+)$')
        if ($m.Success) { try { $copiedAt[$m.Groups[1].Value] = [datetime]::Parse($m.Groups[2].Value) } catch { } }
    }
}
$firstCopy = $null
foreach ($v in $copiedAt.Values) { if ($null -eq $firstCopy -or $v -lt $firstCopy) { $firstCopy = $v } }

$rows = @(); $nChanged = 0; $nUnchanged = 0; $nLate = 0
foreach ($r in $list.Rows) {
    $afterFull = Join-Path $Root "$after/$($r.File)"
    $result = ''
    if ($r.Kind -eq '追加') {
        $result = $(if (Test-Path -LiteralPath $afterFull) { '作成済み' } else { '未作成' })
        if (Test-Path -LiteralPath $afterFull) { $nChanged++ }
    } elseif (-not (Test-Path -LiteralPath $afterFull)) {
        $result = 'コピーなし'
    } else {
        $ba = Get-BeforeAfterLines -Root $Root -RepoPath "$after/$($r.File)"
        if ($ba.HasBefore -and $ba.Lines.Count -eq 0) { $result = '変更なし（調べすぎ）'; $nUnchanged++ } else { $result = '変更あり'; $nChanged++ }
    }
    if ($firstCopy -and $copiedAt.ContainsKey($r.File) -and ($copiedAt[$r.File] - $firstCopy).TotalMinutes -gt 5) { $result += '・後から追加'; $nLate++ }
    $rows += ('| {0} | {1} | {2} | {3} | {4} |' -f $r.File, $r.Kind, $r.DesignIds, ($r.Reason -replace '\|', '／'), $result)
}

# 一覧の「他チームへの依頼」「調べたが対象外にしたもの」の節
$extra = @()
$fm = Read-Frontmatter (Read-Utf8File $filesPath)
foreach ($sec in (Get-MarkdownSections -Text $fm.Body -Level 2)) {
    if ($sec.Title -match '他チームへの依頼|調べたが対象外') { $extra += @('', "## $($sec.Title)") + @($sec.Lines | Where-Object { $_ -notmatch '^\s*（.*）\s*$' -and $_ -notmatch '^\s*<!--' }) }
}

$text = @(
    '---'
    "project: $projectId"
    "design: $designRel"
    "recorded: $(Get-Date -Format 'yyyy-MM-dd')"
    "files: $($list.Rows.Count)"
    "changed: $nChanged"
    "unchanged: $nUnchanged"
    "late: $nLate"
    '---'
    ''
    "# 影響調査の記録：$projectId"
    ''
    '## 設計項目'
) + $designLines + @(
    ''
    '## 対象ファイル'
    ''
    '| ファイル | 種別 | 設計項目 | 理由 | 結果 |'
    '|---|---|---|---|---|'
) + $rows + $extra + @(
    ''
    '## 振り返り'
    ''
    "- 一覧のファイル：$($list.Rows.Count) 件、実際に変えた（作った）ファイル：$nChanged 件"
    "- 調べすぎ（一覧に入れたが変えなかった）：$nUnchanged 件"
    "- 後から追加（最初の影響調査で見落とした）：$nLate 件"
)
$dir = Join-Path $shared 'impact'
if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
$out = Join-Path $dir "$projectId.md"
Write-Utf8File $out (($text -join "`n") + "`n")
Write-Output ("影響調査の記録：{0}（一覧 {1}、変更 {2}、調べすぎ {3}、後から追加 {4}）" -f "impact/$projectId.md", $list.Rows.Count, $nChanged, $nUnchanged, $nLate)
if (-not $NoCommit) {
    & git -C $shared add -- "impact/$projectId.md" 2>&1 | Out-Null
    & git -C $shared commit -q -m "[KNOWLEDGE] $projectId の影響調査の記録" 2>&1 | Out-Null
}
exit 0
