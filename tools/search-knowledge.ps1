<#
.SYNOPSIS
  案件のナレッジ（knowledge/findings、F-）と汎用ナレッジ（G-）から、過去の指摘を検索する。

.DESCRIPTION
  -Module、-Category、-Keyword のどれか1つ以上を指定する。複数指定するとすべてに一致するものを返す。
    -Module   : frontmatter の module に含まれる文字列
    -Category : frontmatter の category と一致するもの（knowledge/categories.md の値）
    -Keyword  : 本文（内容・原因・対策・チェック観点）に含まれる文字列。複数指定するとどれかを含むもの

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/search-knowledge.ps1 -Module 設定管理 -Keyword タイムアウト
#>
param(
    [string]$Module,
    [string]$Category,
    [string[]]$Keyword = @(),
    [string]$Root,
    [switch]$AsJson
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }
if (-not $Module -and -not $Category -and $Keyword.Count -eq 0) {
    Write-Output 'エラー: -Module、-Category、-Keyword のどれかを指定してください'; exit 1
}

$results = @()
$searched = @()
foreach ($r in (Get-KnowledgeRoots $Root)) {
    $dir = Join-Path $r.Dir 'findings'
    $searched += "$($r.Scope)（$dir）"
    if (-not (Test-Path -LiteralPath $dir)) { continue }
    foreach ($f in (Get-ChildItem -LiteralPath $dir -Filter '*.md' -File)) {
        $text = Read-Utf8File $f.FullName
        $fm = Read-Frontmatter $text
        $id = $fm.Meta['id']; if (-not $id) { continue }
        if ($Module -and ([string]$fm.Meta['module']).IndexOf($Module, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
        if ($Category -and $fm.Meta['category'] -ne $Category) { continue }
        if ($Keyword.Count -gt 0) {
            $hit = $false
            foreach ($k in $Keyword) { if ($fm.Body.IndexOf($k, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $hit = $true } }
            if (-not $hit) { continue }
        }
        $view = ''
        foreach ($s in (Get-MarkdownSections -Text $fm.Body -Level 2)) {
            if ($s.Title -eq 'チェック観点') { $view = (($s.Lines | Where-Object { $_.Trim() -ne '' }) -join ' ').Trim() }
        }
        $results += [pscustomobject]@{ Id = $id; Scope = $r.Scope; Category = $fm.Meta['category']; Module = $fm.Meta['module']; CheckPoint = $view; File = $f.FullName }
    }
}

if ($AsJson) {
    [pscustomobject]@{ searched = $searched; results = @($results | Sort-Object Id) } | ConvertTo-Json -Depth 4
} else {
    Write-Output ("検索した場所: {0}" -f ($searched -join '、'))
    if ($results.Count -eq 0) { Write-Output '該当なし' }
    foreach ($x in ($results | Sort-Object Id)) {
        Write-Output ("{0}（{1}）[{2}] {3}：{4}" -f $x.Id, $(if ($x.Scope -eq 'shared') { '汎用' } else { '案件' }), $x.Category, $x.Module, $x.CheckPoint)
    }
}
exit 0
