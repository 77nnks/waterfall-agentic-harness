<#
.SYNOPSIS
  結合テスト項目（tasks/<案件ID>-it.md、templates/integration-test.md の形式）をチェックする。

.DESCRIPTION
  - frontmatter の project、design、status（作成中 / 作成済み）
  - 各項目のIDが IT-001 の形で重複していないか、設計項目IDが設計書にあるか、参照した過去指摘があるか
  - 観点（変化 / 非影響 / 派生 / 条件 / 時系列）：決まった値か（警告）、非影響の項目が1件以上あるか（警告）
  - 観点ごとの項目数と、人が追加した項目（備考に「人が追加」）の数を summary に出す（採用率の目安）
  - 「## 要確認」に残っているもの（設計書にない・食い違う振る舞い）：status が作成中なら警告、作成済みならエラー
  - 設計書の詳細設計（DD-）のうち、どの項目にも対応していないもの
    （「## 対応する項目がない設計項目」にIDと理由を書いたものは除く。status が作成中なら警告、作成済みならエラー）
  結合テストの実施と結果の記録は、このハーネスの範囲外（次の工程で人が行う）。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/check-it.ps1 -Path tasks/P-2026-07-it.md
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Root,
    [switch]$AsJson
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }

$errors = New-Object System.Collections.ArrayList
$warnings = New-Object System.Collections.ArrayList
$fm = Read-Frontmatter (Read-Utf8File $Path)
$status = $fm.Meta['status']
if (-not $fm.Meta['project'] -or $fm.Meta['project'] -match 'XXXX') { [void]$errors.Add('frontmatter: project（案件ID）がありません') }
if (@('作成中', '作成済み') -notcontains $status) { [void]$errors.Add("frontmatter: status「$status」は 作成中 / 作成済み のどちらかにしてください") }

$designIds = Get-ProjectDesignIds -Root $Root -ProjectId $fm.Meta['project'] -DesignFile $fm.Meta['design']
$findingIds = Get-AllFindingIds $Root
$approvals = @{}
if ($fm.Meta['design'] -and (Test-Path -LiteralPath (Join-Path $Root $fm.Meta['design']))) { $approvals = Get-DesignApprovals (Join-Path $Root $fm.Meta['design']) }
$pending = @()

# 表を読む
$rows = @()
$header = $null
$bodyLines = Get-TextLines $fm.Body
for ($i = 0; $i -lt $bodyLines.Count; $i++) {
    $l = $bodyLines[$i].Trim()
    if (-not $l.StartsWith('|')) { continue }
    $cells = @($l.Trim('|').Split('|') | ForEach-Object { $_.Trim() })
    if (-not $header) { if ($cells[0] -eq 'ID') { $header = $cells }; continue }
    if ($cells[0] -match '^-+$') { continue }
    $row = @{}
    for ($c = 0; $c -lt $header.Count; $c++) { $row[$header[$c]] = $(if ($c -lt $cells.Count) { $cells[$c] } else { '' }) }
    $row['_line'] = $i + $fm.BodyStartLine
    $rows += $row
}
if (-not $header) { [void]$errors.Add('結合テスト項目の表（| ID | 設計項目 | … |）がありません') }

$viewpoints = @('変化', '非影響', '派生', '条件', '時系列')
$hasView = ($header -and $header -contains '観点')
if ($header -and -not $hasView) { [void]$warnings.Add('表に「観点」の列がありません（変化 / 非影響 / 派生 / 条件 / 時系列。templates/integration-test.md）') }
$nonImpact = 0
$byView = [ordered]@{}
$humanAdded = 0
$seen = @{}
$covered = @{}
foreach ($r in $rows) {
    $id = $r['ID']; $p = "$id（$($r['_line'])行目）"
    if ($id -notmatch '^IT-\d{3,}$') { [void]$errors.Add("$p IDは IT-001 の形にしてください"); continue }
    if ($seen.ContainsKey($id)) { [void]$errors.Add("$p IDが重複しています") }
    $seen[$id] = $true
    $dids = Split-IdList $r['設計項目']
    if ($dids.Count -eq 0) { [void]$errors.Add("$p 設計項目がありません") }
    foreach ($d in $dids) {
        $covered[$d] = $true
        if ($designIds.Count -gt 0 -and -not $designIds.ContainsKey($d)) { [void]$errors.Add("$p 設計項目 $d が設計書にありません") }
    }
    if ([string]$r['備考'] -match '人が追加') { $humanAdded++ }
    foreach ($k in @('手順', '期待結果')) { if (-not $r[$k]) { [void]$errors.Add("$p ${k}が空です") } }
    if ($hasView) {
        $vs = @(([string]$r['観点']) -split '[、,/／\s]+' | Where-Object { $_ })
        if ($vs.Count -eq 0) { [void]$warnings.Add("$p 観点が空です（$($viewpoints -join ' / ')）") }
        foreach ($v in $vs) { if ($viewpoints -notcontains $v) { [void]$warnings.Add("$p 観点「$v」は $($viewpoints -join ' / ') のどれかにしてください") } }
        if ($vs -contains '非影響') { $nonImpact++ }
        foreach ($v in $vs) { $byView[$v] = 1 + $(if ($byView.Contains($v)) { $byView[$v] } else { 0 }) }
    }
    foreach ($f in [regex]::Matches([string]$r['参照した過去指摘'], '[FG]-\d+')) {
        if (-not $findingIds.ContainsKey($f.Value)) { [void]$errors.Add("$p 指摘 $($f.Value) がナレッジにありません") }
    }
}

if ($hasView -and $rows.Count -gt 0 -and $nonImpact -eq 0) { [void]$warnings.Add('観点が「非影響」の項目がありません（変わってはいけないものが変わらないことを、案件で1件以上確かめる）') }

# 対応する項目がない詳細設計、要確認
$excused = ''
$questions = @()
foreach ($s in (Get-MarkdownSections -Text $fm.Body -Level 2)) {
    if ($s.Title -match '対応する項目がない') { $excused = ($s.Lines -join "`n") }
    if ($s.Title -match '^要確認') {
        $questions = @($s.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -ne 'なし' -and $_ -notmatch '^<!--' })
    }
}
if ($questions.Count -gt 0) {
    $msg = "要確認が $($questions.Count) 件あります（設計書にない・食い違う振る舞い。人に聞いて、答えを項目にしてから消す）：$(($questions | ForEach-Object { $_ -replace '^[-*]\s*', '' }) -join ' / ')"
    if ($status -eq '作成済み') { [void]$errors.Add($msg) } else { [void]$warnings.Add($msg) }
}
$designFile = $fm.Meta['design']
$designName = $(if ($designFile) { [System.IO.Path]::GetFileName($designFile) } else { $null })
foreach ($d in ($designIds.Keys | Sort-Object)) {
    if ($d -notmatch '^DD-') { continue }
    if ($designName -and $designIds[$d] -ne $designName) { continue }
    if ($covered.ContainsKey($d) -or $excused -match [regex]::Escape($d)) { continue }
    if ($approvals.ContainsKey($d) -and $approvals[$d].Approval -ne '承認済み') { $pending += $d; continue }   # 未承認の項目は、承認されてから作る
    $msg = "設計項目 $d に対応する結合テスト項目がありません（対象外なら「対応する項目がない設計項目」に理由を書く）"
    if ($status -eq '作成中') { [void]$warnings.Add($msg) } else { [void]$errors.Add($msg) }
}

if ($pending.Count -gt 0) { [void]$warnings.Add("未承認の設計項目（承認されたら結合テスト項目を作る）：$($pending -join ', ')") }
$summary = [pscustomobject]@{ items = $rows.Count; questions = $questions.Count; humanAdded = $humanAdded; byViewpoint = [pscustomobject]$byView }
if ($AsJson) {
    [pscustomobject]@{ ok = ($errors.Count -eq 0); status = $status; summary = $summary; errors = @($errors); warnings = @($warnings) } | ConvertTo-Json -Depth 4
} else {
    foreach ($e in $errors) { Write-Output "エラー: $e" }
    foreach ($w in $warnings) { Write-Output "警告: $w" }
    if ($errors.Count -eq 0) {
        $vw = @($byView.Keys | ForEach-Object { "$_ $($byView[$_])" }) -join '、'
        Write-Output ("OK: {0} 項目（status: {1}）{2}{3}" -f $summary.items, $status, $(if ($vw) { "　観点：$vw" } else { '' }), $(if ($humanAdded -gt 0) { "　人が追加：$humanAdded" } else { '' }))
    }
}
if ($errors.Count -gt 0) { exit 1 }
exit 0
