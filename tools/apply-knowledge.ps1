<#
.SYNOPSIS
  人が判定したナレッジ提案（knowledge/inbox/KP-*.md）を汎用ナレッジに反映する。

.DESCRIPTION
  提案を人が判定した後に、人が実行する（作業を止めるゲートではなく、案件の後でまとめて行ってよい）。
  - 「判定」が1つでも空なら、何も変更せずに止まる
  - 判定「承認」「修正承認」：
      推奨が「統合（F-xxxx / G-xxxx）」なら、既存の指摘に「発生事例」を追記する
      それ以外は、汎用ナレッジに新しい指摘 G-xxxx を作る
      （1案件＝1リポジトリなので、次の案件に引き継ぐため、承認した指摘はすべて汎用ナレッジに入れる。
        「共有」欄（汎用 / 客先固有）は、指摘の属性として残す）
      （「修正承認」は、提案ファイルの各欄を人が直してから実行する）
  - 判定「却下」：汎用ナレッジの rejected.md に理由（コメント欄）と一緒に追記する
  - 「昇格の提案」が承認されていれば、対応が必要なことを表示する（自動では変更しない）
  - 提案ファイルの status を「判断済み」にする
  - -Commit を付けると、Knowledge-Apply トレーラー付きで commit する
    （commit-msg フックは、このトレーラーのない knowledge/findings への変更を止める）
    汎用ナレッジのリポジトリにも commit する
  汎用ナレッジ（.harness/config.json の sharedKnowledge）が設定されていなければ、何もせずに止まる。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/apply-knowledge.ps1 -Path knowledge/inbox/KP-0001.md -Commit
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Root,
    [switch]$Commit,
    [string]$Date = (Get-Date -Format 'yyyy-MM-dd')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }

$Decisions = @('承認', '修正承認', '却下')
$NewFindingRequired = @('カテゴリ', '内容', '原因', '対策', 'チェック観点')

$text = Read-Utf8File $Path
$fm = Read-Frontmatter $text
$proposalId = $fm.Meta['proposal']
$source = $fm.Meta['source']
if (-not $proposalId -or $proposalId -match 'XXXX') { Write-Output 'エラー: frontmatter の proposal（提案ID）がありません'; exit 1 }
if ($fm.Meta['status'] -eq '判断済み') { Write-Output "エラー: $proposalId は反映済みです"; exit 1 }

$sharedDir = Get-SharedKnowledgeDir $Root
if (-not $sharedDir) { Write-Output 'エラー: 汎用ナレッジが設定されていません。ハーネスのリポジトリで /harness-setup を使い、汎用ナレッジの置き場所を設定してから実行してください。'; exit 1 }
$existing = Get-AllFindingIds $Root

# ---------------------------------------------------------------- 事前チェック（ここでは何も変更しない）
$errors = New-Object System.Collections.ArrayList
$actions = @()
foreach ($s in (Get-MarkdownSections -Text $fm.Body -Level 2 -LineOffset $fm.BodyStartLine)) {
    $isCandidate = $s.Title -match '^候補\s*\d+'
    $isPromotion = $s.Title -match '^昇格'
    if (-not ($isCandidate -or $isPromotion)) { continue }
    $decision = Get-Field $s.Lines '判定'
    $comment = Get-Field $s.Lines 'コメント'
    if ($isPromotion) {
        $proposal = Get-Field $s.Lines '提案'
        $target = Get-Field $s.Lines '対象カテゴリ'
        if (-not $target -and (-not $proposal -or $proposal -match '/')) { continue }  # テンプレートのまま（提案なし）
    }
    if (-not $decision) { [void]$errors.Add("$($s.Title)：判定が空です"); continue }
    if ($Decisions -notcontains $decision) { [void]$errors.Add("$($s.Title)：判定「$decision」は 承認 / 修正承認 / 却下 のどれかにしてください"); continue }
    if ($decision -eq '却下' -and -not $comment) { [void]$errors.Add("$($s.Title)：却下の場合はコメントに理由を書いてください"); continue }

    if ($isPromotion) {
        $actions += [pscustomobject]@{ Kind = 'promotion'; Section = $s; Decision = $decision; Comment = $comment }
        continue
    }
    $recommend = Get-Field $s.Lines '推奨'
    if ($decision -eq '却下') {
        $actions += [pscustomobject]@{ Kind = 'reject'; Section = $s; Comment = $comment }
        continue
    }
    $m = [regex]::Match($(if ($recommend) { $recommend } else { '' }), '統合\s*[（(]\s*([FG]-\d+)\s*[）)]')
    if ($m.Success) {
        if (-not $existing.ContainsKey($m.Groups[1].Value)) { [void]$errors.Add("$($s.Title)：統合先 $($m.Groups[1].Value) がありません"); continue }
        $actions += [pscustomobject]@{ Kind = 'merge'; Section = $s; Target = $m.Groups[1].Value; Comment = $comment }
        continue
    }
    foreach ($k in $NewFindingRequired) {
        if (-not (Get-Field $s.Lines $k)) { [void]$errors.Add("$($s.Title)：新しい指摘として取り込むには「$k」が必要です") }
    }
    $actions += [pscustomobject]@{ Kind = 'new'; Section = $s; Comment = $comment }
}
if ($actions.Count -eq 0 -and $errors.Count -eq 0) { [void]$errors.Add('候補（## 候補N）が1つもありません') }
if ($errors.Count -gt 0) {
    foreach ($e in $errors) { Write-Output "エラー: $e" }
    Write-Output '何も変更していません。提案ファイルを直してから、もう一度 /harness-apply-knowledge を使ってください。'
    exit 1
}

# ---------------------------------------------------------------- 反映
$changed = New-Object System.Collections.ArrayList
$next = @{ F = 1; G = 1 }
foreach ($k in $existing.Keys) {
    $pre = $k.Substring(0, 1); $n = [int]($k -replace '\D', '')
    if ($n -ge $next[$pre]) { $next[$pre] = $n + 1 }
}
$sharedChanged = New-Object System.Collections.ArrayList

function Get-V { param($s, $k) $v = Get-Field $s.Lines $k; if ($v) { return $v } else { return '' } }

foreach ($a in $actions) {
    $s = $a.Section
    switch ($a.Kind) {
        'new' {
            $pre = 'G'
            $id = '{0}-{1:D4}' -f $pre, $next[$pre]; $next[$pre]++
            $body = @(
                '---'
                "id: $id"
                "category: $(Get-V $s 'カテゴリ')"
                "module: $(Get-V $s '対象')"
                "phase_injected: $(Get-V $s '混入工程')"
                "phase_found: $(Get-V $s '発見工程')"
                "severity: $(Get-V $s '重大度')"
                "share: $(Get-V $s '共有')"
                "from: $(if ($fm.Meta['project']) { $fm.Meta['project'] + '/' })$source"
                "proposal: $proposalId"
                '---'
                ''
                '## 内容'
                (Get-V $s '内容')
                ''
                '## 原因'
                (Get-V $s '原因')
                ''
                '## 対策'
                (Get-V $s '対策')
                ''
                '## チェック観点'
                (Get-V $s 'チェック観点')
                ''
            ) -join "`n"
            $out = Join-Path (Join-Path $sharedDir 'findings') "$id.md"
            Write-Utf8File $out $body
            [void]$sharedChanged.Add($out)
            Write-Output "追加: $id（$($s.Title)）→ 汎用ナレッジ"
        }
        'merge' {
            $file = $existing[$a.Target]
            $cur = (Read-Utf8File $file).TrimEnd()
            $entry = "- $Date $proposalId（$source）：$(Get-V $s '内容')"
            if ($cur -notmatch '(?m)^## 発生事例') { $cur += "`n`n## 発生事例" }
            Write-Utf8File $file ($cur + "`n" + $entry + "`n")
            if ($sharedDir -and (Test-IsUnderPath $file $sharedDir)) { [void]$sharedChanged.Add($file) } else { [void]$changed.Add($file) }
            Write-Output "統合: $($a.Target) に発生事例を追記（$($s.Title)）"
        }
        'reject' {
            $rej = Join-Path $sharedDir 'rejected.md'
            if (-not (Test-Path -LiteralPath $rej)) { Write-Utf8File $rej "# 却下したナレッジ候補`n`n| 提案 | 候補 | 内容 | 理由 | 日付 |`n|---|---|---|---|---|`n" }
            $cur = (Read-Utf8File $rej).TrimEnd()
            $summary = (Get-V $s '内容')
            if (-not $summary) { $summary = (Get-V $s '理由') }
            if ($summary.Length -gt 40) { $summary = $summary.Substring(0, 40) + '…' }
            $row = '| {0} | {1} | {2} | {3} | {4} |' -f $proposalId, $s.Title, ($summary -replace '\|', '／'), ($a.Comment -replace '\|', '／'), $Date
            Write-Utf8File $rej ($cur + "`n" + $row + "`n")
            if (-not $sharedChanged.Contains($rej)) { [void]$sharedChanged.Add($rej) }
            Write-Output "却下: $($s.Title) を rejected.md に記録"
        }
        'promotion' {
            if ($a.Decision -eq '却下') { Write-Output "昇格の提案：却下（$($a.Comment)）" }
            else { Write-Output "昇格の提案：$($a.Decision)。提案の内容（$(Get-V $s '提案')）を、別のcommitで反映してください" }
        }
    }
}

# 提案ファイルを判断済みにする
$newText = [regex]::Replace($text, '(?m)^(status:[ \t]*)\S+', '${1}判断済み')
Write-Utf8File $Path $newText
[void]$changed.Add([System.IO.Path]::GetFullPath($Path))

if ($Commit) {
    $rel = @($changed | ForEach-Object { ConvertTo-RepoPath $_ $Root })
    & git -C $Root add -- @rel
    $msg = "[KNOWLEDGE] ナレッジ取り込み $proposalId`n`nKnowledge-Apply: $proposalId"
    & git -C $Root commit -q -m $msg
    if ($LASTEXITCODE -ne 0) { Write-Output 'commit に失敗しました'; exit 1 }
    Write-Output "commit しました：$proposalId"
    if ($sharedChanged.Count -gt 0) {
        $rel = @($sharedChanged | ForEach-Object { ConvertTo-RepoPath $_ $sharedDir })
        & git -C $sharedDir add -- @rel
        $project = $(if ($fm.Meta['project']) { $fm.Meta['project'] } else { Split-Path -Leaf $Root })
        & git -C $sharedDir commit -q -m "[KNOWLEDGE] ナレッジ取り込み $proposalId`n`nKnowledge-Apply: $proposalId`nFrom: $project/$source"
        if ($LASTEXITCODE -ne 0) { Write-Output '汎用ナレッジの commit に失敗しました'; exit 1 }
        Write-Output "汎用ナレッジにも commit しました：$proposalId"
    }
}
exit 0
