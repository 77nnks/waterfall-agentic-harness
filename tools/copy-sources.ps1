<#
.SYNOPSIS
  対象ファイルの一覧（tasks/<案件ID>-files.md）に従って、既存システムから 01_変更前 / 02_変更後 にファイルをコピーする。

.DESCRIPTION
  一覧のファイルは「システム名/元の相対パス」で書く（例：EC/src/config/loader.cpp）。
  システム名ごとのフォルダは .harness/config.json の systems に登録しておく（tools/add-system.ps1）。
    種別「変更」: 既存システムからコピーする。
                  01_変更前/<システム名>/<相対パス> と 02_変更後/<システム名>/<相対パス> の両方に置く
    種別「追加」: 新しく作るファイル。コピーしない（implementer が 02_変更後 に作る）
    種別「範囲外の変更」: 他チームの範囲だが、承認を得て直すファイル。理由が必須。コピーは「変更」と同じ
  汎用ナレッジに team/scope.json（チームの担当範囲の地図）があれば、他チームの範囲（others）と対象外（exclude）の
  ファイルは「変更」「追加」にできない。影響があっても直さないものは「他チームへの依頼」に書く。
  地図にないファイルは注意を出すだけ（地図を育てるきっかけにする）。
  既にコピーしたファイルは上書きしない（02_変更後 の修正を消さないため）。後から一覧に足したファイルだけがコピーされる。
  コピーしたファイルは 01_変更前/コピー記録.csv に、コピー元・更新日時・SHA256・コピーした日時を記録する
  （既存システムに戻すときに、コピーした後に既存システム側が変わっていないかを確かめるため）。
  コピーしたら commit する（件名は [TASKS]）。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/copy-sources.ps1 -Path tasks/P-2026-07-files.md
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Root,
    [switch]$NoCommit
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }

$list = Get-TargetFileList $Path
$systems = Get-SystemRoots $Root
$scope = Get-TeamScope $Root
$notes = @()
$before = Get-BeforeDir
$after = Get-AfterDir
$errors = @()
# 設計項目の承認（承認済みの設計項目のファイルだけをコピーする）
$approvals = @{}
$lfm = (Read-Frontmatter (Read-Utf8File $Path)).Meta
$designRel = $lfm['design']
if ((-not $designRel -or $designRel -match '<') -and $lfm['project']) {
    $tp = Join-Path $Root "tasks/$($lfm['project']).md"
    if (Test-Path -LiteralPath $tp) { $designRel = (Get-TaskList $tp).Meta['design'] }
}
if ($designRel -and $designRel -notmatch '<' -and (Test-Path -LiteralPath (Join-Path $Root $designRel))) { $approvals = Get-DesignApprovals (Join-Path $Root $designRel) }
if (-not $list.HasTable) { $errors += '対象ファイルの表（| ファイル | 種別 | 設計項目 | 理由 |）がありません' }
if ($list.Rows.Count -eq 0 -and $list.HasTable) { $errors += '対象ファイルが1つもありません' }

$plan = @()
foreach ($r in $list.Rows) {
    $p = "$($r.Line)行目 $($r.File)"
    $m = [regex]::Match($r.File, '^([^/]+)/(.+)$')
    if (-not $m.Success -or $r.File -match '\.\.') { $errors += "$p は「システム名/元の相対パス」の形にしてください"; continue }
    $sys = $m.Groups[1].Value; $rel = $m.Groups[2].Value
    if (@('変更', '追加', '範囲外の変更') -notcontains $r.Kind) { $errors += "$p 種別は 変更 / 追加 / 範囲外の変更 のどれかにしてください"; continue }
    $rowIds = Split-IdList $r.DesignIds   # 配列を返す（@() で包まない）
    $notApproved = @($rowIds | Where-Object { $approvals.ContainsKey($_) -and $approvals[$_].Approval -ne '承認済み' })
    if ($notApproved.Count -gt 0) { $errors += "$p の設計項目 $($notApproved -join ', ') はまだ承認されていない（または承認後に変わった）ため、コピーしません。承認されてから一覧に入れてください"; continue }
    $sc = Get-ScopeClass $scope $r.File
    if ($r.Kind -eq '範囲外の変更') {
        if (-not $r.Reason -or $r.Reason.Trim() -eq '') { $errors += "$p 範囲外の変更には理由（誰の承認を得たか）を書いてください"; continue }
    } elseif ($sc.Class -eq 'other') {
        $errors += "$p は $($sc.Team) の範囲です。直さないなら「他チームへの依頼」に移してください。承認を得て直すなら、種別を「範囲外の変更」にして理由を書いてください"; continue
    } elseif ($sc.Class -eq 'exclude') {
        $errors += "$p はチームの担当範囲の地図で対象外です。直さないなら一覧から外し、直すなら種別を「範囲外の変更」にして理由を書いてください"; continue
    } elseif ($sc.Class -eq 'unknown') {
        $notes += "注意: $p はチームの担当範囲の地図（team/scope.json）にありません"
    }
    if ($r.Kind -eq '範囲外の変更') { $notes += "注意: $p は範囲外の変更です（$($r.Reason)）" }
    if ($r.Kind -eq '追加') { continue }
    if (-not $systems.Contains($sys)) { $errors += "$p システム $sys が登録されていません（tools/add-system.ps1 -Name $sys -Path <フォルダ>）"; continue }
    $src = Join-Path $systems[$sys] $rel
    if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { $errors += "$p 既存システムにファイルがありません：$src"; continue }
    $plan += [pscustomobject]@{ Src = $src; Before = "$before/$sys/$rel"; After = "$after/$sys/$rel" }
}
foreach ($n in $notes) { Write-Output $n }
if ($errors.Count -gt 0) { foreach ($e in $errors) { Write-Output "エラー: $e" }; exit 1 }

$copied = @()
$records = @()
foreach ($x in $plan) {
    $did = $false
    foreach ($d in @($x.Before, $x.After)) {
        $dst = Join-Path $Root $d
        if (Test-Path -LiteralPath $dst) { continue }
        $dir = Split-Path -Parent $dst
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Copy-Item -LiteralPath $x.Src -Destination $dst
        $copied += $d
        $did = $true
    }
    if ($did) {
        $item = Get-Item -LiteralPath $x.Src
        $hash = (Get-FileHash -LiteralPath $x.Src -Algorithm SHA256).Hash
        $records += ('"{0}","{1}",{2},{3},{4}' -f ($x.After.Substring($after.Length + 1)), ($x.Src -replace '\\', '/'), $item.LastWriteTime.ToString('yyyy-MM-ddTHH:mm:ss'), $hash, (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss'))
        Write-Output "コピー: $($x.After)"
    }
}
if ($copied.Count -eq 0) { Write-Output '新しくコピーするファイルはありません。'; exit 0 }
$logRel = "$before/コピー記録.csv"
$logPath = Join-Path $Root $logRel
if (-not (Test-Path -LiteralPath $logPath)) { Write-Utf8File $logPath "ファイル,コピー元,コピー元の更新日時,SHA256,コピーした日時`n" }
[System.IO.File]::AppendAllText($logPath, (($records -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
$copied += $logRel
if (-not $NoCommit) {
    & git -C $Root add -- @($copied) 2>&1 | Out-Null
    & git -C $Root commit -q -m ("[TASKS] 対象ファイルをコピーする（{0} 件）" -f $plan.Count) -- @($copied) 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Output 'commit に失敗しました。'; exit 1 }
}
Write-Output ("{0} ファイルを {1} と {2} にコピーしました。" -f $records.Count, $before, $after)
exit 0
