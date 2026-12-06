<#
.SYNOPSIS
  02_変更後 のソースについて、文字コード・改行が 01_変更前 と変わっていないかと、修正箇所が修正コメントで囲まれているかを確認する。

.DESCRIPTION
  1. 文字コードと改行（01_変更前 に同じファイルがあるもの）
       - 文字コード：utf8-bom / utf8 / cp932（Shift_JIS）が 01_変更前 と同じか。01_変更前 が ASCII だけなら、どれでもよい
         02_変更後 が ASCII だけになった場合も、変わっていないものとみなす
       - 改行：多いほう（CRLF / LF）が 01_変更前 と同じか
     エージェントの編集ツールが Shift_JIS のファイルを UTF-8 で保存し直す、CRLF を LF にする、といった事故を見つける。
     新しく作ったファイル（01_変更前 にないもの）は、01_変更前 の同じフォルダにあるファイルの多いほうの文字コード・改行と比べる
     （同じフォルダにファイルがなければ確認しない）。
  2. 修正コメント（lint/change-marker.json の enabled が true のとき。対象は extensions の拡張子だけ。既定は .c と .cpp）
       - 01_変更前 から変わった行（または今回の範囲で変えた行）が、START と END のコメントの間にあるか
       - START と END が対になっているか、案件ID（{project}）が今の案件か
     新しく作ったファイル（01_変更前 にないもの）は、修正コメントの対象外。

  対象範囲は run-lint.ps1 と同じ（Changed / Branch / Range / BeforeAfter）。
  違反があれば終了コード 1。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint/check-source.ps1 -Scope BeforeAfter -Project P-2026-07
#>
param(
    [ValidateSet('Changed', 'Branch', 'Range', 'BeforeAfter')][string]$Scope = 'Changed',
    [string]$BaseRef,
    [string]$Project,
    [string]$Root
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }
if (($Scope -eq 'Range' -or $Scope -eq 'Branch') -and -not $BaseRef) { Write-Output "エラー: -Scope $Scope には -BaseRef が必要です"; exit 1 }
if (-not $Project) {
    $ct = Join-Path $Root '.harness/current-task.json'
    if (Test-Path -LiteralPath $ct) { $b = ((Read-Utf8File $ct) | ConvertFrom-Json).baseBranch; if ($b -match '^release/(.+)$') { $Project = $Matches[1] } }
}
if (-not $Project) { $br = Get-CurrentBranch $Root; if ($br -match '^release/(.+)$') { $Project = $Matches[1] } }

$before = Get-BeforeDir
$after = Get-AfterDir
$markerCfg = $null
$mf = Join-Path $Root 'lint/change-marker.json'
if (Test-Path -LiteralPath $mf) { $markerCfg = (Read-Utf8File $mf) | ConvertFrom-Json }
$markerOn = ($markerCfg -and $markerCfg.enabled -eq $true)

function ConvertTo-MarkerRegex {
    param([string]$Template)
    $kinds = @()
    foreach ($p in $markerCfg.kinds.PSObject.Properties) { $kinds += [regex]::Escape([string]$p.Value) }
    $rx = [regex]::Escape($Template.Trim())
    $rx = $rx -replace '\\\{kind}', ('(?<kind>' + ($kinds -join '|') + ')')
    $rx = $rx -replace '\\\{date}', '(?<date>\S+)'
    $rx = $rx -replace '\\\{project}', '(?<project>\S+)'
    $rx = $rx -replace '\\\{author}', '(?<author>.+?)'
    $rx = $rx -replace '\\ ', '\s+'
    return ('^\s*' + $rx + '\s*$')
}

$violations = @()
$checked = 0
$targets = Get-ChangedTargets -Root $Root -Scope $Scope -BaseRef $BaseRef
foreach ($rp in $targets.Keys) {
    $key = Get-PathKey $rp
    if (-not $key.StartsWith((Get-PathKey ($after + '/')))) { continue }
    $full = Join-Path $Root $rp
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
    $beforeRp = $before + '/' + $rp.Substring($after.Length + 1)
    $beforeFull = Join-Path $Root $beforeRp
    if (-not (Test-Path -LiteralPath $beforeFull -PathType Leaf)) {
        # 新しく作ったファイル：01_変更前 の同じフォルダのファイルに合わせる
        $dir = Split-Path -Parent $beforeFull
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
        $ext = [System.IO.Path]::GetExtension($rp).ToLowerInvariant()
        $sibs = @(Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Extension.ToLowerInvariant() -eq $ext })
        if ($sibs.Count -eq 0) { $sibs = @(Get-ChildItem -LiteralPath $dir -File) }
        $encs = @{}; $nls = @{}
        foreach ($s in $sibs) {
            $sf = Get-SourceFormat $s.FullName
            if ($sf.Encoding -ne 'ascii') { $encs[$sf.Encoding] = 1 + $(if ($encs.ContainsKey($sf.Encoding)) { $encs[$sf.Encoding] } else { 0 }) }
            if ($sf.Newline -ne 'none') { $nls[$sf.Newline] = 1 + $(if ($nls.ContainsKey($sf.Newline)) { $nls[$sf.Newline] } else { 0 }) }
        }
        $checked++
        $fa = Get-SourceFormat $full
        if ($encs.Count -gt 0 -and $fa.Encoding -ne 'ascii') {
            $major = @($encs.GetEnumerator() | Sort-Object Value -Descending)[0].Key
            if ($fa.Encoding -ne $major) { $violations += "${rp}:1: [文字コード] 新しいファイルの文字コード（$($fa.Encoding)）が、同じフォルダの既存のファイル（$major）と違います" }
        }
        if ($nls.Count -gt 0 -and $fa.Newline -ne 'none') {
            $majorNl = @($nls.GetEnumerator() | Sort-Object Value -Descending)[0].Key
            if ($fa.Newline -ne $majorNl) { $violations += "${rp}:1: [改行] 新しいファイルの改行コード（$($fa.Newline)）が、同じフォルダの既存のファイル（$majorNl）と違います" }
        }
        continue
    }
    $checked++

    # 1. 文字コードと改行
    $fb = Get-SourceFormat $beforeFull
    $fa = Get-SourceFormat $full
    if ($fb.Encoding -ne 'ascii' -and $fa.Encoding -ne 'ascii' -and $fb.Encoding -ne $fa.Encoding) {
        $violations += "${rp}:1: [文字コード] 文字コードが変わっています（変更前：$($fb.Encoding)、変更後：$($fa.Encoding)）。元の文字コードで保存し直してください"
    }
    if ($fb.Newline -ne 'none' -and $fa.Newline -ne 'none' -and $fb.Newline -ne $fa.Newline) {
        $violations += "${rp}:1: [改行] 改行コードが変わっています（変更前：$($fb.Newline)、変更後：$($fa.Newline)）。元の改行コードで保存し直してください"
    }

    # 2. 修正コメント
    if (-not $markerOn) { continue }
    $ext = [System.IO.Path]::GetExtension($rp).ToLowerInvariant()
    if (@($markerCfg.extensions | ForEach-Object { ([string]$_).ToLowerInvariant() }) -notcontains $ext) { continue }
    $lim = Limit-ToBeforeAfter -Root $Root -RepoPath $rp -Added $targets[$rp]
    if ($lim.Skip) { continue }
    $changed = $lim.Added
    if ($null -eq $changed) { continue }
    $startRx = ConvertTo-MarkerRegex ([string]$markerCfg.start)
    $endRx = ConvertTo-MarkerRegex ([string]$markerCfg.end)
    $lines = Get-TextLines (Read-SourceText $full)
    $inside = $false; $openLine = 0
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $n = $i + 1
        $l = $lines[$i]
        $ms = [regex]::Match($l, $startRx)
        $me = [regex]::Match($l, $endRx)
        if ($ms.Success) {
            if ($inside) { $violations += "${rp}:${n}: [修正コメント] 前の START（$openLine 行目）に END がないまま、次の START があります" }
            $inside = $true; $openLine = $n
            if ($Project -and $ms.Groups['project'].Value -ne $Project -and $changed.ContainsKey($n)) { $violations += "${rp}:${n}: [修正コメント] 案件IDが $Project ではありません（$($ms.Groups['project'].Value)）" }
            continue
        }
        if ($me.Success) {
            if (-not $inside) { $violations += "${rp}:${n}: [修正コメント] END に対応する START がありません" }
            $inside = $false
            continue
        }
        if ($changed.ContainsKey($n) -and -not $inside -and $l.Trim() -ne '') {
            $violations += "${rp}:${n}: [修正コメント] 修正コメント（START〜END）の外で変更されています。lint/change-marker.json の書式で囲んでください"
        }
    }
    if ($inside) { $violations += "${rp}:${openLine}: [修正コメント] START に対応する END がありません" }
}

foreach ($v in $violations) { Write-Output $v }
Write-Output ("ソースの形式：{0} ファイル、違反 {1} 件（修正コメントのチェック：{2}）" -f $checked, $violations.Count, $(if ($markerOn) { '有効' } else { '無効' }))
if ($violations.Count -gt 0) { exit 1 }
exit 0
