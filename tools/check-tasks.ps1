<#
.SYNOPSIS
  タスク定義（tasks/*.md）の必須項目と参照先をチェックする。

.DESCRIPTION
  - 各タスクに、設計項目・修正するファイル・受け入れ条件・検証方法・参照した過去指摘があるか
  - 設計項目IDが docs/design/ の設計書に存在するか
  - 参照した過去指摘が、案件（knowledge/findings/、F-）か汎用ナレッジ（G-）に存在するか（「該当なし（理由: …）」は可）
  - 状態が決められた値（未着手 / 実装中 / 保留 / 要確認 / 完了）か
  - 対象ファイルの一覧（tasks/<案件ID>-files.md）があるとき、修正するファイルが 02_変更後/ の下にあり、一覧に載っているか
  - frontmatter の design の設計書があり、タスクの設計項目が承認済みか（設計項目ごとに承認できる。tools/approve-design.ps1）
    承認後に中身が変わった設計項目のタスクは「要確認」になっていること（tools/sync-design.ps1 -Mark）
  - 依存タスクが存在するか、循環していないか
  - 承認済みの設計項目（DD-）のうち、どのタスクにも対応していないもの（未承認の項目は注意だけ）
    （「## 対応するタスクがない設計項目」にIDと理由を書いたものは除く）
  計画は人の承認なしで始めるため、このチェックが通ることが実装開始の条件になる（schedule-tasks.ps1）。

  エラーがあれば終了コード 1。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/check-tasks.ps1 -Path tasks/P-2026-07.md
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Root,
    [switch]$AsJson
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }

function Test-TaskFile {
    param([string]$Path, [string]$Root)
    $errors = New-Object System.Collections.ArrayList
    $warnings = New-Object System.Collections.ArrayList
    $parsed = Get-TaskList $Path
    $tasks = $parsed.Tasks
    $designIds = Get-ProjectDesignIds -Root $Root -ProjectId $parsed.Meta['project'] -DesignFile $parsed.Meta['design']
    $findingIds = Get-AllFindingIds $Root
    $statuses = Get-TaskStatuses
    # 対象ファイルの一覧（変更前後のフォルダで管理する案件）
    $listed = $null
    $filesList = Join-Path $Root ("tasks/{0}-files.md" -f $parsed.Meta['project'])
    if ($parsed.Meta['project'] -and (Test-Path -LiteralPath $filesList)) {
        $listed = @{}
        foreach ($r in (Get-TargetFileList $filesList).Rows) { $listed[(Get-PathKey ((Get-AfterDir) + '/' + $r.File))] = $true }
    }

    if ($tasks.Count -eq 0) { [void]$errors.Add('タスク（## T-xxx）が1つもありません') }

    # 設計の承認：設計項目ごと
    $approvals = @{}
    $designRel = $parsed.Meta['design']
    if (-not $designRel -or $designRel -match '<') { [void]$errors.Add('frontmatter: design（設計書のパス）がありません') }
    else {
        $designPath = Join-Path $Root $designRel
        if (-not (Test-Path -LiteralPath $designPath)) { [void]$errors.Add("設計書 $designRel がありません") }
        else { $approvals = Get-DesignApprovals $designPath }
    }

    $seen = @{}
    foreach ($t in $tasks) {
        $p = "$($t.Id)（$($t.Line)行目）"
        if ($seen.ContainsKey($t.Id)) { [void]$errors.Add("$p タスクIDが重複しています") }
        $seen[$t.Id] = $t

        if ($t.DesignIds.Count -eq 0) { [void]$errors.Add("$p 設計項目がありません") }
        foreach ($d in $t.DesignIds) {
            if ($designIds.Count -gt 0 -and -not $designIds.ContainsKey($d)) {
                [void]$errors.Add("$p 設計項目 $d が docs/design/ の設計書にありません")
            } elseif ($approvals.ContainsKey($d) -and $t.Status -ne '要確認') {
                $a = $approvals[$d].Approval
                if ($a -eq '未承認') { [void]$errors.Add("$p 設計項目 $d はまだ承認されていません。人が承認してから（tools/approve-design.ps1）タスクにしてください") }
                elseif ($a -eq '変更あり') { [void]$errors.Add("$p 設計項目 $d は承認後に変わっています。tools/sync-design.ps1 -Path tasks/$($parsed.Meta['project']).md -Mark でタスクを「要確認」にしてください") }
            }
        }
        if ($t.Files.Count -eq 0) { [void]$errors.Add("$p 修正するファイルがありません（並行実行の判定に使うので必須です）") }
        foreach ($f in $t.Files) {
            $frp = ConvertTo-RepoPath $f $Root
            if ($null -eq $frp) { [void]$errors.Add("$p 修正するファイル $f がリポジトリの外を指しています"); continue }
            if ($null -ne $listed) {
                if (-not (Get-PathKey $frp).StartsWith((Get-PathKey ((Get-AfterDir) + '/')))) { [void]$errors.Add("$p 修正するファイル $f は $(Get-AfterDir)/ の下のファイルにしてください") }
                elseif (-not $listed.ContainsKey((Get-PathKey $frp))) { [void]$errors.Add("$p 修正するファイル $f が対象ファイルの一覧（tasks/$($parsed.Meta['project'])-files.md）にありません") }
            }
        }
        if ($t.Acceptance.Count -eq 0) { [void]$errors.Add("$p 受け入れ条件がありません") }
        if (-not $t.Verification) { [void]$errors.Add("$p 検証方法がありません") }

        $fnd = $t.Findings
        if (-not $fnd) {
            [void]$errors.Add("$p 参照した過去指摘が空です（ない場合は「該当なし（理由: …）」と書く）")
        } elseif ($fnd -match '^該当なし') {
            if ($fnd -notmatch '理由\s*[:：]\s*[^）)\s]') { [void]$errors.Add("$p 「該当なし」の理由が書かれていません") }
        } else {
            $refs = [regex]::Matches($fnd, '[FG]-\d+')
            if ($refs.Count -eq 0) { [void]$errors.Add("$p 参照した過去指摘に指摘ID（F-xxxx / G-xxxx）がありません") }
            foreach ($r in $refs) {
                if (-not $findingIds.ContainsKey($r.Value)) { [void]$errors.Add("$p 指摘 $($r.Value) がナレッジにありません") }
            }
        }
        if ($statuses -notcontains $t.Status) { [void]$errors.Add("$p 状態「$($t.Status)」は次のどれかにしてください：$($statuses -join ' / ')") }
        if (-not $t.DependsRaw) { [void]$errors.Add("$p 依存タスクがありません（ない場合は「なし」と書く）") }
    }

    foreach ($t in $tasks) {
        foreach ($d in $t.DependsOn) {
            if (-not $seen.ContainsKey($d)) { [void]$errors.Add("$($t.Id) 依存タスク $d が存在しません") }
        }
    }

    # 循環の検出
    $state = @{}
    $cycle = $null
    $visit = $null
    $visit = {
        param($id, $stack)
        if ($state[$id] -eq 1) { return ($stack + $id) -join ' → ' }
        if ($state[$id] -eq 2) { return $null }
        $state[$id] = 1
        foreach ($d in $seen[$id].DependsOn) {
            if ($seen.ContainsKey($d)) {
                $c = & $visit $d ($stack + $id)
                if ($c) { return $c }
            }
        }
        $state[$id] = 2
        return $null
    }
    foreach ($id in $seen.Keys) {
        if (-not $cycle) { $cycle = & $visit $id @() }
    }
    if ($cycle) { [void]$errors.Add("依存タスクが循環しています：$cycle") }

    # 対応するタスクがない設計項目
    $excused = ''
    foreach ($s in (Get-MarkdownSections -Text (Read-Utf8File $Path) -Level 2)) { if ($s.Title -match '対応するタスクがない') { $excused = ($s.Lines -join "`n") } }
    $covered = @{}
    foreach ($t in $tasks) { foreach ($d in $t.DesignIds) { $covered[$d] = $true } }
    $designFile = $parsed.Meta['design']
    $pending = @()
    foreach ($id in ($designIds.Keys | Sort-Object)) {
        if ($id -notmatch '^DD-') { continue }
        if ($designFile -and $designIds[$id] -ne [System.IO.Path]::GetFileName($designFile)) { continue }
        if ($approvals.ContainsKey($id) -and $approvals[$id].Approval -ne '承認済み') { if (-not $covered.ContainsKey($id)) { $pending += $id }; continue }
        if (-not $covered.ContainsKey($id) -and $excused -notmatch [regex]::Escape($id)) { [void]$errors.Add("設計項目 $id に対応するタスクがありません（対象外なら「対応するタスクがない設計項目」にIDと理由を書く）") }
    }

    if ($pending.Count -gt 0) { [void]$warnings.Add("未承認の設計項目（承認されたらタスクにする）：$($pending -join ', ')") }
    return [pscustomobject]@{ Errors = @($errors); Warnings = @($warnings); Tasks = $tasks }
}

$result = Test-TaskFile -Path $Path -Root $Root
if ($AsJson) {
    [pscustomobject]@{ ok = ($result.Errors.Count -eq 0); errors = $result.Errors; warnings = $result.Warnings } | ConvertTo-Json -Depth 4
} else {
    foreach ($e in $result.Errors) { Write-Output "エラー: $e" }
    foreach ($w in $result.Warnings) { Write-Output "警告: $w" }
    if ($result.Errors.Count -eq 0) { Write-Output "OK: $($result.Tasks.Count) タスク" }
}
if ($result.Errors.Count -gt 0) { exit 1 }
exit 0
