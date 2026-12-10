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
if (-not $fm.Meta['status']) { Write-Output 'エラー: frontmatter の status がありません'; exit 1 }
if ($fm.Meta['status'] -eq '判断済み') { Write-Output "エラー: $proposalId は反映済みです"; exit 1 }

$sharedDir = Get-SharedKnowledgeDir $Root
if (-not $sharedDir) { Write-Output 'エラー: 汎用ナレッジが設定されていません。ハーネスのリポジトリで /harness-setup を使い、汎用ナレッジの置き場所を設定してから実行してください。'; exit 1 }
# 同じ汎用ナレッジへ複数の案件から同時に採番・反映しない。
$common = & git -C $sharedDir rev-parse --path-format=absolute --git-common-dir 2>$null
if ($LASTEXITCODE -ne 0) { Write-Output 'エラー: 汎用ナレッジの Git リポジトリを確認してください。'; exit 1 }
try {
    $lock = [System.IO.File]::Open((Join-Path $common 'harness-knowledge.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
} catch {
    Write-Output 'エラー: 汎用ナレッジの反映を開始できません。他の反映が終わってから再試行してください。'
    exit 1
}

function Save-KnowledgeChanges {
    param([string]$Repo, [hashtable]$Writes, [string]$Message)
    if ($Writes.Count -eq 0) { return }
    $paths = @($Writes.Keys | ForEach-Object { ConvertTo-RepoPath $_ $Repo })
    $original = @{}
    $new = @()
    try {
        foreach ($file in $Writes.Keys) {
            $original[$file] = $null
            if (Test-Path -LiteralPath $file -PathType Leaf) { $original[$file] = [System.IO.File]::ReadAllBytes($file) }
            Write-Utf8File $file $Writes[$file]
        }
        foreach ($path in $paths) {
            & git -C $Repo ls-files --error-unmatch -- $path 2>$null | Out-Null
            if ($LASTEXITCODE -ne 0) { $new += $path }
        }
        if ($new.Count -gt 0) {
            & git -C $Repo add --intent-to-add -- @new 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw '新しいファイルを Git に登録できませんでした。' }
        }
        & git -C $Repo commit -q -m $Message --only -- @paths 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'commit に失敗しました。' }
    } catch {
        if ($new.Count -gt 0) { & git -C $Repo reset -q -- @new 2>&1 | Out-Null }
        foreach ($file in $original.Keys) {
            if (-not (Test-Path -LiteralPath $file -PathType Leaf) -or (Read-Utf8File $file) -cne $Writes[$file]) { continue }
            if ($null -eq $original[$file]) { Remove-Item -LiteralPath $file }
            else { [System.IO.File]::WriteAllBytes($file, $original[$file]) }
        }
        throw
    }
}

try {
    $existing = Get-AllFindingIds $Root
    $project = $(if ($fm.Meta['project']) { $fm.Meta['project'] } else { Split-Path -Leaf $Root })
    $receipt = 'Knowledge-Apply-Key: ' + (Get-TextHash "$project/${proposalId}/$source")
    $digest = 'Knowledge-Proposal: ' + (Get-TextHash $text)
    $sharedCommit = @()
    if ($Commit) { $sharedCommit = @(& git -C $sharedDir log -1 --format=%B --fixed-strings "--grep=$receipt" 2>$null) }
    $sharedDone = $sharedCommit -contains $receipt
    if ($sharedDone -and $sharedCommit -notcontains $digest) {
        Write-Output 'エラー: 汎用ナレッジへ反映した時点から提案が変わっています。反映済みの提案内容を確認してください。'
        exit 1
    }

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
    $changed = @{}
    $next = @{ F = 1; G = 1 }
    foreach ($k in $existing.Keys) {
        $pre = $k.Substring(0, 1); $n = [int]($k -replace '\D', '')
        if ($n -ge $next[$pre]) { $next[$pre] = $n + 1 }
    }
    $sharedChanged = @{}

    function Get-V { param($s, $k) $v = Get-Field $s.Lines $k; if ($v) { return $v } else { return '' } }

    foreach ($a in $actions) {
        $s = $a.Section
        switch ($a.Kind) {
            'new' {
                if ($sharedDone) { continue }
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
                $sharedChanged[$out] = $body
                Write-Output "追加: $id（$($s.Title)）→ 汎用ナレッジ"
            }
            'merge' {
                $file = $existing[$a.Target]
                $isShared = Test-IsUnderPath $file $sharedDir
                if ($isShared -and $sharedDone) { continue }
                $writes = $(if ($isShared) { $sharedChanged } else { $changed })
                $cur = $(if ($writes.ContainsKey($file)) { $writes[$file] } else { Read-Utf8File $file }).TrimEnd()
                $entry = "- $Date $proposalId（$source）：$(Get-V $s '内容')"
                if ($cur -notmatch '(?m)^## 発生事例') { $cur += "`n`n## 発生事例" }
                $writes[$file] = $cur + "`n" + $entry + "`n"
                Write-Output "統合: $($a.Target) に発生事例を追記（$($s.Title)）"
            }
            'reject' {
                if ($sharedDone) { continue }
                $rej = Join-Path $sharedDir 'rejected.md'
                $cur = if ($sharedChanged.ContainsKey($rej)) { $sharedChanged[$rej].TrimEnd() }
                    elseif (Test-Path -LiteralPath $rej -PathType Leaf) { (Read-Utf8File $rej).TrimEnd() }
                    else { "# 却下したナレッジ候補`n`n| 提案 | 候補 | 内容 | 理由 | 日付 |`n|---|---|---|---|---|" }
                $summary = (Get-V $s '内容')
                if (-not $summary) { $summary = (Get-V $s '理由') }
                if ($summary.Length -gt 40) { $summary = $summary.Substring(0, 40) + '…' }
                $row = '| {0} | {1} | {2} | {3} | {4} |' -f $proposalId, $s.Title, ($summary -replace '\|', '／'), ($a.Comment -replace '\|', '／'), $Date
                $sharedChanged[$rej] = $cur + "`n" + $row + "`n"
                Write-Output "却下: $($s.Title) を rejected.md に記録"
            }
            'promotion' {
                if ($a.Decision -eq '却下') { Write-Output "昇格の提案：却下（$($a.Comment)）" }
                else { Write-Output "昇格の提案：$($a.Decision)。提案の内容（$(Get-V $s '提案')）を、別のcommitで反映してください" }
            }
        }
    }

    # 共有側を先に確定する。案件側で失敗しても、次の実行では共有側の commit を使って続ける。
    $proposalPath = [System.IO.Path]::GetFullPath($Path)
    $changed[$proposalPath] = [regex]::Replace($text, '(?m)^(status:[ 	]*)\S+', '${1}判断済み')
    if ($Commit) {
        foreach ($entry in @(@{ Repo = $sharedDir; Writes = $sharedChanged }, @{ Repo = $Root; Writes = $changed })) {
            $related = @($entry.Writes.Keys | Where-Object { $_ -ne $proposalPath } | ForEach-Object { ConvertTo-RepoPath $_ $entry.Repo })
            if ($related.Count -eq 0) { continue }
            $dirty = @(& git -C $entry.Repo status --porcelain --untracked-files=all -- @related)
            if ($LASTEXITCODE -ne 0 -or $dirty.Count -gt 0) {
                Write-Output "エラー: 反映先のファイルに作業中の変更があります。保存してから再試行してください。$($dirty -join ' / ')"
                exit 1
            }
        }
        $msg = "[KNOWLEDGE] ナレッジ取り込み $proposalId`n`nKnowledge-Apply: $proposalId"
        try { Save-KnowledgeChanges $sharedDir $sharedChanged "$msg`nFrom: $project/$source`n$receipt`n$digest" }
        catch { Write-Output "エラー: 汎用ナレッジの反映に失敗しました。再実行できます。$($_.Exception.Message)"; exit 1 }
        if ($sharedDone -or $sharedChanged.Count -gt 0) { Write-Output "汎用ナレッジの commit を確認しました：$proposalId" }
        try { Save-KnowledgeChanges $Root $changed $msg }
        catch { Write-Output "エラー: 案件側の反映に失敗しました。再実行できます。$($_.Exception.Message)"; exit 1 }
        Write-Output "commit しました：$proposalId"
    } else {
        foreach ($file in $sharedChanged.Keys) { Write-Utf8File $file $sharedChanged[$file] }
        foreach ($file in $changed.Keys) { Write-Utf8File $file $changed[$file] }
    }
    exit 0
} finally {
    $lock.Dispose()
}
