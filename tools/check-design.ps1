<#
.SYNOPSIS
  設計書（docs/design/*.html）が書き方のルールを守っているかをチェックする。

.DESCRIPTION
  - <meta name="project"> と <meta name="status">（作成中 / 承認済み）があるか
  - 設計項目（<section id>）のIDが BD-001 / DD-001 の形で、同じ案件の設計書（meta project が同じもの）の中で重複していないか
    （設計項目IDは案件ごとに独立しているので、別の案件と同じIDでもよい）
  - 各設計項目に、IDで始まる見出しがあるか
  - 詳細設計（DD-）に data-from があり、参照先の基本設計（BD-）が同じ案件の設計書に存在するか
  - 詳細設計から参照されていない基本設計（警告）

  設計の承認では、人がこのチェックと点検（harness-design-checklist Skill）の指摘を確認してから、
  status を「承認済み」に書き換える。承認済みでない設計書を参照するタスクは、check-tasks.ps1 でエラーになる。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/check-design.ps1 -Path docs/design/P-2026-07.html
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
$info = Get-DesignInfo $Path

if (-not $info.Project) { [void]$errors.Add('<meta name="project" content="案件ID"> がありません') }
if (-not $info.Status) { [void]$errors.Add('<meta name="status" content="作成中"> がありません') }
elseif (@('作成中', '承認済み') -notcontains $info.Status) { [void]$errors.Add("status「$($info.Status)」は 作成中 / 承認済み のどちらかにしてください") }
if ($info.Sections.Count -eq 0) { [void]$errors.Add('設計項目（<section id="...">）が1つもありません') }

# 他の設計書の項目（重複と参照先の確認用）
$others = @{}
$designDir = Join-Path $Root 'docs/design'
if (Test-Path -LiteralPath $designDir) {
    foreach ($f in (Get-ChildItem -LiteralPath $designDir -Filter *.html -Recurse -File)) {
        if ([System.IO.Path]::GetFullPath($f.FullName) -eq [System.IO.Path]::GetFullPath($Path)) { continue }
        $oi = Get-DesignInfo $f.FullName
        if (-not $info.Project -or $oi.Project -ne $info.Project) { continue }   # 別の案件の設計書は対象外
        foreach ($s in $oi.Sections) { if ($s.Id) { $others[$s.Id] = $f.Name } }
    }
}

$mine = @{}
foreach ($s in $info.Sections) {
    $p = "$($s.Line)行目"
    if (-not $s.Id) { [void]$errors.Add("$p <section> に id がありません"); continue }
    if ($s.Id -notmatch '^(BD|DD)-\d{3,}$') { [void]$errors.Add("$p ID「$($s.Id)」は BD-001 / DD-001 の形にしてください") }
    if ($mine.ContainsKey($s.Id)) { [void]$errors.Add("$p ID $($s.Id) がこの設計書の中で重複しています") }
    if ($others.ContainsKey($s.Id)) { [void]$errors.Add("$p ID $($s.Id) は $($others[$s.Id]) でも使われています") }
    $mine[$s.Id] = $s
    if (-not $s.Heading.StartsWith($s.Id)) { [void]$errors.Add("$p $($s.Id) の見出しが「$($s.Id) …」で始まっていません") }
    if ($s.ItemStatus -and @('作成中', '承認済み') -notcontains $s.ItemStatus) { [void]$errors.Add("$p $($s.Id) の data-status「$($s.ItemStatus)」は 作成中 / 承認済み のどちらかにしてください") }
    if ($s.ItemStatus -eq '承認済み' -and -not $s.ApprovedHash) { [void]$warnings.Add("$($s.Id) は承認済みですが、承認したときの内容が記録されていません。/harness-approve で承認し直すと、承認後の変更を見つけられます") }
    if ($s.Approval -eq '変更あり') { [void]$warnings.Add("$($s.Id) は承認したあとで中身が変わっています。未承認として扱います（承認し直すまで、この項目のタスクは「要確認」）") }
}
$referenced = @{}
foreach ($s in $info.Sections) {
    if ($s.Id -notmatch '^DD-') { continue }
    if ($s.From.Count -eq 0) { [void]$errors.Add("$($s.Line)行目 $($s.Id) に data-from（元の基本設計のID）がありません"); continue }
    foreach ($f in $s.From) {
        $referenced[$f] = $true
        if (-not $mine.ContainsKey($f) -and -not $others.ContainsKey($f)) { [void]$errors.Add("$($s.Line)行目 $($s.Id) の data-from「$f」が同じ案件の設計書にありません") }
    }
}
foreach ($s in $info.Sections) {
    if ($s.Id -match '^BD-' -and -not $referenced.ContainsKey($s.Id)) { [void]$warnings.Add("$($s.Id) を参照する詳細設計（DD-）がありません") }
}

if ($AsJson) {
    $items = @($info.Sections | Where-Object { $_.Id } | ForEach-Object { [pscustomobject]@{ id = $_.Id; approval = $_.Approval } })
    [pscustomobject]@{ ok = ($errors.Count -eq 0); status = $info.Status; project = $info.Project; items = $items; errors = @($errors); warnings = @($warnings) } | ConvertTo-Json -Depth 4
} else {
    foreach ($e in $errors) { Write-Output "エラー: $e" }
    foreach ($w in $warnings) { Write-Output "警告: $w" }
    if ($errors.Count -eq 0) {
        $ok = @($info.Sections | Where-Object { $_.Approval -eq '承認済み' }).Count
        Write-Output ("OK: 設計項目 {0} 件（status: {1}、承認済み {2} 件）" -f $info.Sections.Count, $info.Status, $ok)
    }
}
if ($errors.Count -gt 0) { exit 1 }
exit 0
