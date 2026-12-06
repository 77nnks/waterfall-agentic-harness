<#
.SYNOPSIS
  案件MD（指摘のまとめ。templates/project-findings.md の形式）の書き方をチェックする。

.DESCRIPTION
  - frontmatter の project、author があるか
  - 各指摘に必須項目があるか
  - カテゴリが knowledge/categories.md にあるか
  - 混入工程・発見工程・重大度・共有が決められた値か
  - 原因が「確認不足」「不注意」だけになっていないか
  - チェック観点が Yes/No で答えられる形（「〜か」で終わる）か（警告）

  エラーがあれば終了コード 1。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint-findings.ps1 -Path knowledge/projects/P-2026-07.md
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Root,
    [switch]$AsJson
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }

$Phases = @('基本設計', '詳細設計', '実装', '結合テスト', '総合テスト', '運用')
$Severities = @('高', '中', '低')
$Shares = @('汎用', '客先固有')
$VagueCauses = @('確認不足', '不注意', '確認漏れ', 'ミス', 'うっかり', '注意不足', '考慮不足', '考慮漏れ')
$Required = @('カテゴリ', '対象', '混入工程', '発見工程', '重大度', '共有', '内容', '原因', '対策', 'チェック観点')

$errors = New-Object System.Collections.ArrayList
$warnings = New-Object System.Collections.ArrayList
$categories = Get-Categories (Join-Path $Root 'knowledge/categories.md')

$fm = Read-Frontmatter (Read-Utf8File $Path)
if (-not $fm.Meta['project'] -or $fm.Meta['project'] -match 'XXXX') { [void]$errors.Add('frontmatter: project（案件ID）がありません') }
if (-not $fm.Meta['author'] -or $fm.Meta['author'] -match '^<') { [void]$errors.Add('frontmatter: author（記入者）がありません') }

$findings = @()
foreach ($s in (Get-MarkdownSections -Text $fm.Body -Level 2 -LineOffset $fm.BodyStartLine)) {
    if ($s.Title -match '^指摘\s*\d+') { $findings += $s }
}
if ($findings.Count -eq 0) { [void]$warnings.Add('指摘（## 指摘N）が1つもありません') }

foreach ($s in $findings) {
    $p = "$($s.Title)（$($s.Line)行目）"
    $v = @{}
    foreach ($k in $Required) {
        $v[$k] = Get-Field $s.Lines $k
        if (-not $v[$k]) { [void]$errors.Add("$p ${k} が空です") }
    }
    if ($v['カテゴリ'] -and $categories.Count -gt 0 -and ($categories -notcontains $v['カテゴリ'])) {
        [void]$errors.Add("$p カテゴリ「$($v['カテゴリ'])」は knowledge/categories.md にありません")
    }
    foreach ($k in @('混入工程', '発見工程')) {
        if ($v[$k] -and ($Phases -notcontains $v[$k])) { [void]$errors.Add("$p ${k}「$($v[$k])」は次のどれかにしてください：$($Phases -join ' / ')") }
    }
    if ($v['重大度'] -and ($Severities -notcontains $v['重大度'])) { [void]$errors.Add("$p 重大度は 高 / 中 / 低 のどれかにしてください") }
    if ($v['共有'] -and ($Shares -notcontains $v['共有'])) { [void]$errors.Add("$p 共有は 汎用 / 客先固有 のどちらかにしてください") }
    if ($v['原因']) {
        $c = ($v['原因'] -replace '[\s。、．，・]', '')
        if ($VagueCauses -contains $c) { [void]$errors.Add("$p 原因が「$($v['原因'])」だけです。なぜ漏れたかまで書いてください") }
    }
    if ($v['チェック観点'] -and $v['チェック観点'] -notmatch '(か|か。|\?|？)$') {
        [void]$warnings.Add("$p チェック観点は Yes/No で答えられる形（「〜があるか」など）にしてください")
    }
}

if ($AsJson) {
    [pscustomobject]@{ ok = ($errors.Count -eq 0); errors = @($errors); warnings = @($warnings) } | ConvertTo-Json -Depth 4
} else {
    foreach ($e in $errors) { Write-Output "エラー: $e" }
    foreach ($w in $warnings) { Write-Output "警告: $w" }
    if ($errors.Count -eq 0) { Write-Output "OK: $($findings.Count) 件の指摘" }
}
if ($errors.Count -gt 0) { exit 1 }
exit 0
