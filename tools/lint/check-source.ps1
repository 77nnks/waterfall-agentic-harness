<#
.SYNOPSIS
  02_変更後 のソースについて、文字コード・改行が 01_変更前 と変わっていないかを確認する。

.DESCRIPTION
  1. 文字コードと改行（01_変更前 に同じファイルがあるもの）
       - 文字コード：utf8-bom / utf8 / cp932（Shift_JIS）が 01_変更前 と同じか。01_変更前 が ASCII だけなら、どれでもよい
         02_変更後 が ASCII だけになった場合も、変わっていないものとみなす
       - 改行：多いほう（CRLF / LF）が 01_変更前 と同じか
     エージェントの編集ツールが Shift_JIS のファイルを UTF-8 で保存し直す、CRLF を LF にする、といった事故を見つける。
     新しく作ったファイル（01_変更前 にないもの）は、01_変更前 の同じフォルダにあるファイルの多いほうの文字コード・改行と比べる
     （同じフォルダにファイルがなければ確認しない）。
  修正コメントの形はハーネスでは決めない。現場の決まりがあれば、独自Lintのルール（lint/rules/L-xxx.yaml）に足す。

  対象範囲は run-lint.ps1 と同じ（Changed / Branch / Range / BeforeAfter）。
  違反があれば終了コード 1。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint/check-source.ps1 -Scope BeforeAfter
#>
param(
    [ValidateSet('Changed', 'Branch', 'Range', 'BeforeAfter')][string]$Scope = 'Changed',
    [string]$BaseRef,
    [string]$Root
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }
if (($Scope -eq 'Range' -or $Scope -eq 'Branch') -and -not $BaseRef) { Write-Output "エラー: -Scope $Scope には -BaseRef が必要です"; exit 1 }
$before = Get-BeforeDir
$after = Get-AfterDir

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

}

foreach ($v in $violations) { Write-Output $v }
Write-Output ("ソースの形式：{0} ファイル、違反 {1} 件" -f $checked, $violations.Count)
if ($violations.Count -gt 0) { exit 1 }
exit 0
