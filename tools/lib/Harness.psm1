# ハーネス共通の関数
# 正式な実行環境は PowerShell 7。Git のフックが 5.1 で動く場合に備えて、5.1 でも動くように書く
#   - ??、三項演算子、&&、ConvertFrom-Json -AsHashtable は使わない
#   - ファイルは UTF-8（BOMなし）で読み書きする
#   - このファイル自体は UTF-8（BOM付き）で保存する（5.1 で日本語を正しく読むため）

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# 変更前後のフォルダ（1案件＝1リポジトリの直下に置く。中は「システム名/元の相対パス」）
$script:BeforeDir = '01_変更前'
$script:AfterDir = '02_変更後'

# 日本語のパスを扱うための設定
#   - git が日本語のパスを "\346\227..." のように表示しないようにする（core.quotepath=false）
#   - git の出力（UTF-8）を正しく読む
$env:GIT_CONFIG_COUNT = '1'
$env:GIT_CONFIG_KEY_0 = 'core.quotepath'
$env:GIT_CONFIG_VALUE_0 = 'false'
try { [Console]::OutputEncoding = $script:Utf8NoBom } catch { }

# ---------------------------------------------------------------- 入出力

function Read-Utf8File {
    param([Parameter(Mandatory)][string]$Path)
    return [System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $Path).ProviderPath, [System.Text.Encoding]::UTF8)
}

function Write-Utf8File {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $full = [System.IO.Path]::GetFullPath($Path)
    $dir = [System.IO.Path]::GetDirectoryName($full)
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($full, $Text, $script:Utf8NoBom)
}

function Get-Cp932Encoding {
    # Shift_JIS（CP932）。PowerShell 7（.NET）では、使う前にコードページを登録する
    try { return [System.Text.Encoding]::GetEncoding(932) } catch { }
    try { [System.Text.Encoding]::RegisterProvider([System.Text.CodePagesEncodingProvider]::Instance) } catch { }
    return [System.Text.Encoding]::GetEncoding(932)
}

function Get-SourceFormat {
    # ソースの文字コードと改行を調べる
    #   Encoding : utf8-bom / utf8 / cp932（UTF-8 として読めないもの）/ ascii（ASCII だけ。どの文字コードとも見分けられない）
    #   Newline  : crlf / lf（多いほう）/ none（改行なし）
    param([Parameter(Mandatory)][string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $Path).ProviderPath)
    $enc = 'ascii'
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $enc = 'utf8-bom' }
    else {
        $high = $false
        foreach ($b in $bytes) { if ($b -ge 0x80) { $high = $true; break } }
        if ($high) {
            try { [void](New-Object System.Text.UTF8Encoding($false, $true)).GetString($bytes); $enc = 'utf8' } catch { $enc = 'cp932' }
        }
    }
    $crlf = 0; $lf = 0
    for ($i = 0; $i -lt $bytes.Length; $i++) {
        if ($bytes[$i] -eq 0x0A) { if ($i -gt 0 -and $bytes[$i - 1] -eq 0x0D) { $crlf++ } else { $lf++ } }
    }
    $nl = $(if ($crlf + $lf -eq 0) { 'none' } elseif ($crlf -ge $lf) { 'crlf' } else { 'lf' })
    return [pscustomobject]@{ Encoding = $enc; Newline = $nl; Crlf = $crlf; Lf = $lf }
}

function Read-SourceText {
    # ソースを、その文字コードで読む（UTF-8 として読めなければ Shift_JIS として読む）
    param([Parameter(Mandatory)][string]$Path)
    $full = (Resolve-Path -LiteralPath $Path).ProviderPath
    $f = Get-SourceFormat $full
    if ($f.Encoding -eq 'cp932') { return [System.IO.File]::ReadAllText($full, (Get-Cp932Encoding)) }
    return [System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8)
}

function Get-TextLines {
    param([AllowEmptyString()][string]$Text)
    return ($Text -replace "`r`n", "`n") -split "`n"
}

function Read-StdinUtf8 {
    # 標準入力を UTF-8 として読む（Windows PowerShell 5.1 のコンソール文字コードに左右されない）
    $in = [Console]::OpenStandardInput()
    $ms = New-Object System.IO.MemoryStream
    $in.CopyTo($ms)
    return [System.Text.Encoding]::UTF8.GetString($ms.ToArray()).TrimStart([char]0xFEFF)
}

function Write-StdoutUtf8 {
    # 標準出力に UTF-8 で書く（フックの JSON 用）
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $out = [Console]::OpenStandardOutput()
    $bytes = $script:Utf8NoBom.GetBytes($Text)
    $out.Write($bytes, 0, $bytes.Length)
    $out.Flush()
}

function Set-Utf8Console {
    # フックの標準入出力で日本語が化けないようにする
    try {
        [Console]::OutputEncoding = $script:Utf8NoBom
        [Console]::InputEncoding = $script:Utf8NoBom
    } catch { }
}

# ---------------------------------------------------------------- パス

function Get-RepoRoot {
    param([string]$StartDir = (Get-Location).ProviderPath)
    $root = $null
    try {
        Push-Location -LiteralPath $StartDir
        $root = (& git rev-parse --show-toplevel 2>$null)
    } catch { } finally { Pop-Location }
    if ($root) { return [System.IO.Path]::GetFullPath(($root | Select-Object -First 1)) }
    return [System.IO.Path]::GetFullPath($StartDir)
}

function ConvertTo-RepoPath {
    # リポジトリルートからの相対パス（区切りは /）に変換する。ルートの外なら $null
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Root)
    $p = $Path.Trim().Trim('"').Trim("'")
    if ($p -eq '') { return $null }
    if ([System.IO.Path]::IsPathRooted($p)) { $full = [System.IO.Path]::GetFullPath($p) }
    else { $full = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($Root, $p)) }
    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $fullN = $full -replace '\\', '/'
    $rootN = $rootFull -replace '\\', '/'
    if ($fullN.Equals($rootN, [System.StringComparison]::OrdinalIgnoreCase)) { return '' }
    if ($fullN.StartsWith($rootN + '/', [System.StringComparison]::OrdinalIgnoreCase)) {
        return $fullN.Substring($rootN.Length + 1)
    }
    return $null
}

function Get-PathKey {
    # 重なり判定用のキー（Windows のファイルシステムに合わせて大文字小文字を区別しない）
    param([string]$RepoPath)
    return ($RepoPath -replace '\\', '/').TrimStart('.', '/').ToLowerInvariant()
}

# ---------------------------------------------------------------- Markdown

function Remove-InlineComment {
    # 「値  # コメント」のコメントを取り除く。C# のように直前が空白でない # は残す
    param([AllowEmptyString()][string]$Value)
    return ($Value -replace '\s+#\s.*$', '' -replace '<!--.*?-->', '').Trim()
}

function Read-Frontmatter {
    # 先頭の --- で囲まれた部分を「キー: 値」として読む。値が [a, b] ならリストにする
    param([AllowEmptyString()][string]$Text)
    $meta = [ordered]@{}
    $lines = Get-TextLines $Text
    if ($lines.Count -lt 2 -or $lines[0].Trim() -ne '---') {
        return [pscustomobject]@{ Meta = $meta; Body = $Text; BodyStartLine = 1 }
    }
    $end = -1
    for ($i = 1; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -eq '---') { $end = $i; break } }
    if ($end -lt 0) { return [pscustomobject]@{ Meta = $meta; Body = $Text; BodyStartLine = 1 } }
    for ($i = 1; $i -lt $end; $i++) {
        $m = [regex]::Match($lines[$i], '^([\p{L}_][\p{L}\p{N}_-]*)\s*:\s*(.*)$')
        if (-not $m.Success) { continue }
        $v = Remove-InlineComment $m.Groups[2].Value
        if ($v -match '^\[(.*)\]$') {
            $items = @()
            foreach ($x in ($Matches[1] -split ',')) {
                $t = $x.Trim().Trim('"').Trim("'")
                if ($t -ne '') { $items += $t }
            }
            $meta[$m.Groups[1].Value] = $items
        } else {
            $meta[$m.Groups[1].Value] = $v.Trim('"').Trim("'")
        }
    }
    $body = ($lines[($end + 1)..($lines.Count - 1)] -join "`n")
    return [pscustomobject]@{ Meta = $meta; Body = $body; BodyStartLine = $end + 2 }
}

function Get-MarkdownSections {
    # 指定レベルの見出し（既定 ##）ごとに分ける
    param([AllowEmptyString()][string]$Text, [int]$Level = 2, [int]$LineOffset = 1)
    $prefix = ('#' * $Level) + ' '
    $sections = @()
    $current = $null
    $lines = Get-TextLines $Text
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($line.StartsWith($prefix)) {
            if ($current) { $sections += $current }
            $current = [pscustomobject]@{ Title = $line.Substring($prefix.Length).Trim(); Lines = @(); Line = $i + $LineOffset }
        } elseif ($line -match '^#{1,' + ($Level - 1) + '} ' -and $Level -gt 1) {
            if ($current) { $sections += $current }
            $current = $null
        } elseif ($current) {
            $current.Lines += $line
        }
    }
    if ($current) { $sections += $current }
    return ,$sections
}

function Get-Field {
    # 「- キー: 値」の値を返す。見つからなければ $null
    param([string[]]$Lines, [Parameter(Mandatory)][string]$Key)
    $pattern = '^\s*-\s*' + [regex]::Escape($Key) + '\s*[:：]\s*(.*)$'
    foreach ($l in $Lines) {
        $m = [regex]::Match($l, $pattern)
        if ($m.Success) { return (Remove-InlineComment $m.Groups[1].Value) }
    }
    return $null
}

function Get-ListField {
    # 「- キー:」の下にインデントされた「- 項目」を配列で返す。同じ行に値があればそれも含める
    param([string[]]$Lines, [Parameter(Mandatory)][string]$Key)
    $pattern = '^(\s*)-\s*' + [regex]::Escape($Key) + '\s*[:：]\s*(.*)$'
    $items = @()
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $m = [regex]::Match($Lines[$i], $pattern)
        if (-not $m.Success) { continue }
        $indent = $m.Groups[1].Value.Length
        $inline = Remove-InlineComment $m.Groups[2].Value
        if ($inline -ne '') { $items += $inline }
        for ($j = $i + 1; $j -lt $Lines.Count; $j++) {
            $n = [regex]::Match($Lines[$j], '^(\s*)-\s+(.*)$')
            if ($Lines[$j].Trim() -eq '') { continue }
            if (-not $n.Success -or $n.Groups[1].Value.Length -le $indent) { break }
            $v = Remove-InlineComment ($n.Groups[2].Value -replace '^\[[ xX]\]\s*', '')
            if ($v -ne '') { $items += $v }
        }
        break
    }
    return ,$items
}

function Split-IdList {
    param([AllowEmptyString()][string]$Value)
    $ids = @()
    if (-not $Value) { return ,$ids }
    foreach ($x in ($Value -split '[,、，\s]+')) { if ($x.Trim() -ne '') { $ids += $x.Trim() } }
    return ,$ids
}

# ---------------------------------------------------------------- タスク

function Get-TaskList {
    # tasks/*.md を読み、タスクの配列を返す
    param([Parameter(Mandatory)][string]$Path)
    $fm = Read-Frontmatter (Read-Utf8File $Path)
    $tasks = @()
    foreach ($s in (Get-MarkdownSections -Text $fm.Body -Level 2 -LineOffset $fm.BodyStartLine)) {
        $m = [regex]::Match($s.Title, '^(T-\d+)\s*(.*)$')
        if (-not $m.Success) { continue }
        $lines = @()
        foreach ($l in $s.Lines) { if ($l.Trim() -eq '---') { break }; $lines += $l }
        $deps = Get-Field $lines '依存タスク'
        $depIds = @()
        if ($deps -and $deps -notmatch '^(なし|-|無し)$') { $depIds = Split-IdList $deps }
        $tasks += [pscustomobject]@{
            Id           = $m.Groups[1].Value
            Title        = $m.Groups[2].Value.Trim()
            Line         = $s.Line
            DesignIds    = Split-IdList (Get-Field $lines '設計項目')
            Files        = Get-ListField $lines '修正するファイル'
            DependsOn    = $depIds
            DependsRaw   = $deps
            Acceptance   = Get-ListField $lines '受け入れ条件'
            Verification = Get-Field $lines '検証方法'
            Findings     = Get-Field $lines '参照した過去指摘'
            Status       = $(if (Get-Field $lines '状態') { Get-Field $lines '状態' } else { '未着手' })
            DesignStamp  = Get-Field $lines '設計の確認'
            PrevStatus   = Get-Field $lines '確認前の状態'
        }
    }
    return [pscustomobject]@{ Meta = $fm.Meta; Tasks = $tasks }
}

function Get-DesignIds {
    # 設計書HTMLの <section id="..."> を集める
    param([Parameter(Mandatory)][string]$DesignDir)
    $ids = @{}
    if (-not (Test-Path -LiteralPath $DesignDir)) { return $ids }
    foreach ($f in (Get-ChildItem -LiteralPath $DesignDir -Filter *.html -Recurse -File)) {
        $text = Read-Utf8File $f.FullName
        foreach ($m in [regex]::Matches($text, '<section\b[^>]*\bid\s*=\s*"([^"]+)"')) {
            $ids[$m.Groups[1].Value] = $f.Name
        }
    }
    return $ids
}

function Get-DesignInfo {
    # 設計書HTMLの状態（meta name="status"）、案件ID（meta name="project"）、設計項目の一覧を返す
    #   設計項目ごとの承認：section の data-status（作成中 / 承認済み）と data-approved（承認したときの内容のハッシュ）
    #   Approval：承認済み（承認後に変わっていない）/ 変更あり（承認後に中身が変わった。承認し直すまで未承認として扱う）/ 未承認
    param([Parameter(Mandatory)][string]$Path)
    $text = Read-Utf8File $Path
    $meta = @{}
    foreach ($m in [regex]::Matches($text, '<meta\s+name\s*=\s*"([^"]+)"\s+content\s*=\s*"([^"]*)"')) { $meta[$m.Groups[1].Value] = $m.Groups[2].Value }
    $lines = Get-TextLines $text
    $sections = @()
    # 項目ごとの承認（approve-design.ps1）を使った設計書では、meta の status は項目の承認に使わない
    #   （全部を承認したあとで足した項目が、承認なしで「承認済み」になるのを防ぐ）
    $perItem = ($text -match '<section\b[^>]*\bdata-approved\s*=')
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $m = [regex]::Match($lines[$i], '<section\b([^>]*)>')
        if (-not $m.Success) { continue }
        $attrs = $m.Groups[1].Value
        $id = [regex]::Match($attrs, '\bid\s*=\s*"([^"]+)"').Groups[1].Value
        $from = [regex]::Match($attrs, '\bdata-from\s*=\s*"([^"]*)"').Groups[1].Value
        $heading = ''
        for ($j = $i; $j -lt [Math]::Min($i + 4, $lines.Count); $j++) {
            $h = [regex]::Match($lines[$j], '<h[1-4][^>]*>(.*?)</h[1-4]>')
            if ($h.Success) { $heading = ($h.Groups[1].Value -replace '<[^>]+>', '').Trim(); break }
        }
        $fromIds = Split-IdList ($from -replace ',', ' ')   # Split-IdList は配列を返す（@() で包むと二重になる）
        $itemStatus = [regex]::Match($attrs, '\bdata-status\s*=\s*"([^"]*)"').Groups[1].Value
        $approvedHash = [regex]::Match($attrs, '\bdata-approved\s*=\s*"([^"]*)"').Groups[1].Value
        # 承認の属性を除き、設計項目ID、参照元と本文を承認対象にする。
        $body = @()
        for ($j = $i + 1; $j -lt $lines.Count; $j++) {
            if ($lines[$j] -match '</section>') { break }
            $l = $lines[$j].Trim()
            if ($l) { $body += $l }
        }
        $references = ($fromIds | Sort-Object -Unique) -join ','
        $hash = Get-TextHash (@($id, $references) + $body -join "`n")
        $approval = '未承認'
        if ($itemStatus -eq '承認済み' -and $approvedHash) {
            $approval = $(if ($approvedHash -eq $hash) { '承認済み' } else { '変更あり' })
        } elseif ($meta['status'] -eq '承認済み' -and -not $perItem) {
            $approval = '承認済み'    # 項目承認がなかった版の設計書は approve-design で移行する
        }
        $sections += [pscustomobject]@{ Id = $id; From = $fromIds; Heading = $heading; Line = $i + 1; ItemStatus = $itemStatus; ApprovedHash = $approvedHash; Hash = $hash; Approval = $approval }
    }
    return [pscustomobject]@{ Path = $Path; Status = $meta['status']; Project = $meta['project']; Sections = $sections }
}

# 工程の名前（記録や save-step -Step に使う）と、その依頼のスキルの名前
$script:StepSkills = [ordered]@{
    'impact' = 'harness-step-impact'; 'plan' = 'harness-step-tasks'; 'it' = 'harness-step-test-items'
    'design-change' = 'harness-step-design-change'; 'wave' = 'harness-step-worktrees'; 'implement' = 'harness-step-implement'
    'review' = 'harness-step-review'; 'integrate' = 'harness-step-integrate'
}
# 以前の版のスキルの名前（ハーネスを更新するときに片付ける）
$script:OldSkillNames = [ordered]@{
    'start' = 'harness-start'; 'setup' = 'harness-setup'; 'systems' = 'harness-systems'; 'new-project' = 'harness-new-project'
    'design-review' = 'harness-design-review'; 'approve' = 'harness-approve'; 'run' = 'harness-run'; 'complete' = 'harness-complete'
    'knowledge' = 'harness-knowledge'; 'apply-knowledge' = 'harness-apply-knowledge'; 'team-map' = 'harness-team-map'; 'update-harness' = 'harness-update'
    'impact' = 'harness-step-impact'; 'plan' = 'harness-step-tasks'; 'it' = 'harness-step-test-items'; 'design-change' = 'harness-step-design-change'
    'wave' = 'harness-step-worktrees'; 'implement' = 'harness-step-implement'; 'review' = 'harness-step-review'; 'integrate' = 'harness-step-integrate'
    'check-and-retry' = 'harness-check-and-retry'; 'design-check' = 'harness-design-checklist'; 'propose-knowledge' = 'harness-propose-knowledge'
    'review-diff' = 'harness-review-diff'; 'search-knowledge' = 'harness-search-knowledge'; 'task-breakdown' = 'harness-task-breakdown'; 'team-profile' = 'harness-team-profile'
}

function Get-StepSkillName {
    param([Parameter(Mandatory)][string]$Step)
    if ($script:StepSkills.Contains($Step)) { return $script:StepSkills[$Step] }
    return $Step
}

function Get-OldSkillNames {
    # 以前の版のスキルの名前 → 今の名前
    return $script:OldSkillNames
}

function Get-StepPrompt {
    # 工程ごとの決まった依頼（.github/skills/<工程>/SKILL.md）を読み、<案件ID>・<タスクID> に値を入れて返す
    #   チャット（Copilot Chat で /<工程> と呼ぶスキル）とまとめ役が同じ文面を使うため
    #   担当のエージェントは、本文の先頭の「この依頼は **<エージェント>** エージェントが行います」
    #   （人の操作の依頼は「スクリプトの実行だけを **operator** エージェントに任せます」）
    #   （スキルの frontmatter に決まった項目がないため。Copilot が読まない項目を書くと、読み込みに失敗するおそれがある）
    #   -Step は工程の名前（impact、plan など。記録に残る名前）か、スキルの名前（harness-step-impact など）
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Step, [hashtable]$Values = @{})
    $skill = Get-StepSkillName $Step
    $file = Join-Path $Root ".github/skills/$skill/SKILL.md"
    if (-not (Test-Path -LiteralPath $file)) { throw "依頼のファイル .github/skills/$skill/SKILL.md がありません" }
    $raw = Read-Utf8File $file
    $fm = Read-Frontmatter $raw
    $agent = ''
    $am = [regex]::Match($fm.Body, '\*\*([A-Za-z0-9_-]+)\*\* エージェント(が行います|に任せます)')
    if ($am.Success) { $agent = $am.Groups[1].Value }
    $body = $fm.Body.Trim()
    $map = @{ project = '案件ID'; task = 'タスクID' }
    foreach ($k in $map.Keys) {
        $ph = '<' + $map[$k] + '>'
        if ($Values.ContainsKey($k) -and [string]$Values[$k]) { $body = $body.Replace($ph, [string]$Values[$k]) }
        elseif ($k -eq 'task' -and $body.Contains($ph)) { throw "依頼 $Step に入れる値がありません：task" }
    }
    return [pscustomobject]@{ Step = $Step; Agent = $agent; Text = $body; Version = ("{0}@{1}" -f $Step, (Get-TextHash $raw)) }
}

function Get-AgentModel {
    # .github/agents/<名前>.agent.md の model（記録用。リストならそのまま）
    param([Parameter(Mandatory)][string]$Root, [string]$Agent)
    if (-not $Agent) { return '' }
    $f = Join-Path $Root ".github/agents/$Agent.agent.md"
    if (-not (Test-Path -LiteralPath $f)) { return '' }
    $m = [regex]::Match((Read-Utf8File $f), '(?m)^model\s*:\s*(.+)$')
    if (-not $m.Success) { return '' }
    return (($m.Groups[1].Value -replace "[\[\]'`"]", '') -replace '\s*,\s*', '|').Trim()
}

function Get-HarnessVersion {
    # このリポジトリのハーネス（tools、.github、lint、templates）を最後に変えた commit（記録用）
    param([Parameter(Mandatory)][string]$Root)
    $h = @(& git -C $Root log -1 --format=%h -- tools .github lint templates AGENTS.md 2>$null)
    if ($h.Count -gt 0 -and $h[0]) { return [string]$h[0] }
    return ''
}

function Add-StepRecord {
    # 工程の実行を tasks/metrics/<案件ID>-agents.csv に1行足す（まとめ役とチャットの両方）
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$ProjectId, [string]$Task, [string]$Agent, [string]$Step,
          [string]$ExitCode = '', [string]$Seconds = '', [string]$Prompt = '', [string]$Via = 'chat')
    $csv = Join-Path $Root "tasks/metrics/$ProjectId-agents.csv"
    $dir = Split-Path -Parent $csv
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if (-not (Test-Path -LiteralPath $csv)) { Write-Utf8File $csv "time,task,agent,step,exitCode,seconds,prompt,model,harness,via`n" }
    $line = "{0},{1},{2},{3},{4},{5},{6},{7},{8},{9}`n" -f (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss'), $Task, $Agent, $Step, $ExitCode, $Seconds, $Prompt, (Get-AgentModel $Root $Agent), (Get-HarnessVersion $Root), $Via
    [System.IO.File]::AppendAllText($csv, $line, (New-Object System.Text.UTF8Encoding($false)))
    return "tasks/metrics/$ProjectId-agents.csv"
}

function Get-UninvestigatedItems {
    # 承認済みの詳細設計（DD-）のうち、対象ファイルの一覧にまだIDが出てこないもの（影響調査がまだの項目）
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$DesignPath, [string]$FilesPath)
    $text = $(if ($FilesPath -and (Test-Path -LiteralPath $FilesPath)) { (Read-Frontmatter (Read-Utf8File $FilesPath)).Body } else { '' })
    $text = [regex]::Replace($text, '(?s)<!--.*?-->', '')   # 書き方の例（コメント）は数えない
    $out = @()
    foreach ($s in (Get-DesignInfo $DesignPath).Sections) {
        if ($s.Id -notmatch '^DD-' -or $s.Approval -ne '承認済み') { continue }
        if ($text -notmatch ('(?<![\w-])' + [regex]::Escape($s.Id) + '(?![\w])')) { $out += $s.Id }
    }
    return ,$out
}

function Get-OrchestratorLock {
    # まとめ役（run-project.ps1）が動いていれば、その情報を返す（.harness/run-project.lock。プロセスが終わっていれば $null）
    param([Parameter(Mandatory)][string]$Root)
    $f = Join-Path $Root '.harness/run-project.lock'
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try { $l = (Read-Utf8File $f) | ConvertFrom-Json } catch { return $null }
    $p = Get-Process -Id ([int]$l.pid) -ErrorAction SilentlyContinue
    if (-not $p) { return $null }
    # 開始時刻が違えば、同じ番号の別のプロセス（JSON の読み込みで日時に変わることがあるので、日時として比べる）
    try { if ([Math]::Abs(($p.StartTime.ToUniversalTime() - ([datetime]$l.started).ToUniversalTime()).TotalSeconds) -gt 2) { return $null } } catch { return $null }
    return $l
}

function Test-HasCommit {
    # リポジトリに commit が1つでもあれば $true（git init しただけなら $false）
    param([Parameter(Mandatory)][string]$Root)
    & git -C $Root rev-parse --verify -q HEAD 2>$null | Out-Null
    return ($LASTEXITCODE -eq 0)
}

function Get-MainBranch {
    # merge 先のブランチ：main があれば main、なければ master、どちらもなければ main
    param([Parameter(Mandatory)][string]$Root)
    foreach ($b in @('main', 'master')) {
        & git -C $Root show-ref --verify --quiet "refs/heads/$b"
        if ($LASTEXITCODE -eq 0) { return $b }
    }
    return 'main'
}

function Get-HarnessPaths {
    # ハーネスが入れるファイルとフォルダ（tools/install-harness.ps1 と同じ）
    return @('AGENTS.md', '.gitattributes', '.gitignore',
        '.github/agents', '.github/skills', '.github/hooks', '.github/instructions', '.github/copilot-instructions.md',
        '.githooks', 'tools', 'templates', 'lint', 'knowledge/README.md', 'knowledge/categories.md', 'docs/harness')
}

function Save-HarnessCommit {
    # commit されていないハーネスのファイルを commit する。commit が1つもなければ main に最初の commit を作る
    #   ローカルだけのリポジトリでは、git init のあとに commit しないまま使い始めることがある。
    #   ハーネスが commit されていないと、タスクの worktree（commit から作る）にハーネスが入らない
    param([Parameter(Mandatory)][string]$Root)
    $first = -not (Test-HasCommit $Root)
    if ($first) { & git -C $Root symbolic-ref HEAD refs/heads/main 2>&1 | Out-Null }
    $paths = @(Get-HarnessPaths | Where-Object { Test-Path -LiteralPath (Join-Path $Root $_) })
    $new = @()
    if ($paths.Count -gt 0) { $new = @(& git -C $Root ls-files --others --exclude-standard -- $paths 2>$null) }
    if ($new.Count -eq 0 -and -not $first) { return $null }
    if ($new.Count -gt 0) { & git -C $Root add -- $new 2>&1 | Out-Null }
    $msg = $(if ($first) { '[HARNESS] 最初の commit（ハーネスを導入する）' } else { '[HARNESS] commit されていなかったハーネスのファイルを記録する' })
    & git -C $Root commit -q --allow-empty -m $msg 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { return 'エラー' }
    return $msg
}

function Test-OtherOrchestrator {
    # ほかのプロセスでまとめ役が動いていれば $true（まとめ役の中から呼ばれたときは、同じプロセスなので $false）
    param([Parameter(Mandatory)][string]$Root)
    $l = Get-OrchestratorLock $Root
    return ($null -ne $l -and [int]$l.pid -ne $PID)
}

function Set-OrchestratorLock {
    param([Parameter(Mandatory)][string]$Root, [switch]$Clear)
    $f = Join-Path $Root '.harness/run-project.lock'
    if ($Clear) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force }; return }
    $me = Get-Process -Id $PID
    $started = ''
    try { $started = $me.StartTime.ToString('o') } catch { }
    Write-Utf8File $f (([pscustomobject]@{ pid = $PID; started = $started; time = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss') }) | ConvertTo-Json)
}

function Get-TextHash {
    # 文字列の SHA256 の先頭12桁（設計項目の内容の比較に使う）
    param([AllowEmptyString()][string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text)) } finally { $sha.Dispose() }
    return (-join ($bytes[0..5] | ForEach-Object { $_.ToString('x2') }))
}

function Get-DesignApprovals {
    # 設計項目ID → 承認の状態（承認済み / 変更あり / 未承認）とハッシュ
    param([Parameter(Mandatory)][string]$Path)
    $map = @{}
    foreach ($s in (Get-DesignInfo $Path).Sections) { if ($s.Id) { $map[$s.Id] = $s } }
    return $map
}

function Get-ProjectDesignIds {
    # 案件の設計項目ID（キー：ID、値：設計書のファイル名）
    #   meta project がその案件の設計書と、-DesignFile で指定した設計書が対象。
    #   設計項目IDは案件ごとに独立している（別の案件の BD-001 とは別物）
    param([Parameter(Mandatory)][string]$Root, [string]$ProjectId, [string]$DesignFile)
    $ids = @{}
    $dir = Join-Path $Root 'docs/design'
    $target = $(if ($DesignFile) { [System.IO.Path]::GetFullPath((Join-Path $Root $DesignFile)) } else { $null })
    if (-not (Test-Path -LiteralPath $dir)) { return $ids }
    foreach ($f in (Get-ChildItem -LiteralPath $dir -Filter *.html -Recurse -File)) {
        $info = Get-DesignInfo $f.FullName
        $isTarget = ($target -and [System.IO.Path]::GetFullPath($f.FullName) -eq $target)
        if (-not $isTarget -and (-not $ProjectId -or $info.Project -ne $ProjectId)) { continue }
        foreach ($s in $info.Sections) { if ($s.Id) { $ids[$s.Id] = $f.Name } }
    }
    return $ids
}

function Get-FindingIds {
    param([Parameter(Mandatory)][string]$FindingsDir)
    $ids = @{}
    if (-not (Test-Path -LiteralPath $FindingsDir)) { return $ids }
    foreach ($f in (Get-ChildItem -LiteralPath $FindingsDir -Filter '*.md' -File)) {
        $id = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
        if ($id -match '^[FG]-\d+$') { $ids[$id] = $f.FullName }
    }
    return $ids
}

function Get-Categories {
    # knowledge/categories.md の表の1列目を返す
    param([Parameter(Mandatory)][string]$Path)
    $cats = @()
    if (-not (Test-Path -LiteralPath $Path)) { return ,$cats }
    foreach ($l in (Get-TextLines (Read-Utf8File $Path))) {
        $m = [regex]::Match($l, '^\|\s*([^|]+?)\s*\|')
        if (-not $m.Success) { continue }
        $v = $m.Groups[1].Value
        if ($v -eq 'カテゴリ' -or $v -match '^-+$') { continue }
        $cats += $v
    }
    return ,$cats
}

# ---------------------------------------------------------------- Lint

$script:LangExtensions = @{
    cpp    = @('.c', '.cc', '.cpp', '.cxx', '.h', '.hh', '.hpp', '.hxx')
    csharp = @('.cs')
}

function Get-LintRules {
    param([Parameter(Mandatory)][string]$RulesDir)
    $rules = @()
    if (-not (Test-Path -LiteralPath $RulesDir)) { return ,$rules }
    foreach ($f in (Get-ChildItem -LiteralPath $RulesDir -Filter *.yaml -File | Sort-Object Name)) {
        $meta = (Read-Frontmatter ("---`n" + (Read-Utf8File $f.FullName) + "`n---")).Meta
        $rules += [pscustomobject]@{
            Id       = $meta['id']
            From     = $meta['from']
            Severity = $(if ($meta['severity']) { $meta['severity'] } else { 'error' })
            Lang     = $meta['lang']
            Pattern  = $meta['pattern']
            Message  = $meta['message']
            Scope    = $(if ($meta['scope']) { $meta['scope'] } else { 'new-code-only' })
            File     = $f.FullName
        }
    }
    return ,$rules
}

function Test-RuleAppliesTo {
    param($Rule, [string]$Path)
    $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    $exts = $script:LangExtensions[$Rule.Lang]
    if (-not $exts) { return $false }
    return ($exts -contains $ext)
}

function Invoke-LintRules {
    # 1ファイルに独自ルールを適用し、違反の配列を返す
    #   $AddedLines を渡すと、scope が new-code-only のルールはその行だけを見る
    param(
        [Parameter(Mandatory)]$Rules,
        [Parameter(Mandatory)][string]$FullPath,
        [Parameter(Mandatory)][string]$RepoPath,
        [hashtable]$AddedLines = $null
    )
    $violations = @()
    $applicable = @($Rules | Where-Object { Test-RuleAppliesTo $_ $RepoPath })
    if ($applicable.Count -eq 0) { return ,$violations }
    $lines = Get-TextLines (Read-SourceText $FullPath)
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $lineNo = $i + 1
        $line = $lines[$i]
        $prev = $(if ($i -gt 0) { $lines[$i - 1] } else { '' })
        # 理由のない抑制コメント
        foreach ($sm in [regex]::Matches($line, 'lint-ignore\s+(L-\d+)(\s*:\s*(\S.*))?')) {
            if (-not $sm.Groups[3].Success -or $sm.Groups[3].Value.Trim() -eq '') {
                if ($null -eq $AddedLines -or $AddedLines.ContainsKey($lineNo)) {
                    $violations += [pscustomobject]@{ Rule = 'SUPPRESS'; Severity = 'error'; Path = $RepoPath; Line = $lineNo
                        Text = $line.Trim(); Message = "抑制コメントに理由がありません（例：lint-ignore $($sm.Groups[1].Value): 理由）" }
                }
            }
        }
        foreach ($r in $applicable) {
            if ($r.Scope -eq 'new-code-only' -and $null -ne $AddedLines -and -not $AddedLines.ContainsKey($lineNo)) { continue }
            if (-not [regex]::IsMatch($line, $r.Pattern)) { continue }
            $sup = 'lint-ignore\s+' + [regex]::Escape($r.Id) + '\s*:\s*\S'
            if ([regex]::IsMatch($line, $sup) -or [regex]::IsMatch($prev, $sup)) { continue }
            $violations += [pscustomobject]@{ Rule = $r.Id; Severity = $r.Severity; Path = $RepoPath; Line = $lineNo
                Text = $line.Trim(); Message = $r.Message }
        }
    }
    return ,$violations
}

function Get-ViolationKey {
    # ベースライン照合用のキー（行番号は使わない。行がずれても同じ違反とみなす）
    param($Violation)
    return ("{0}`t{1}`t{2}" -f $Violation.Rule, (Get-PathKey $Violation.Path), $Violation.Text)
}

function Get-AddedLines {
    # git diff -U0 から追加された行番号を集める（キー：行番号）
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$RepoPath, [switch]$Staged, [string]$BaseRef, [switch]$WorkingTree)
    $added = @{}
    $gitArgs = @('-C', $Root, 'diff', '--no-color', '-U0')
    if ($BaseRef -and $WorkingTree) { $gitArgs += $BaseRef }
    elseif ($BaseRef) { $gitArgs += @($BaseRef, 'HEAD') }
    elseif ($Staged) { $gitArgs += '--cached' } else { $gitArgs += 'HEAD' }
    $gitArgs += @('--', $RepoPath)
    $diff = & git @gitArgs 2>$null
    foreach ($l in $diff) {
        $m = [regex]::Match($l, '^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@')
        if (-not $m.Success) { continue }
        $start = [int]$m.Groups[1].Value
        $count = $(if ($m.Groups[2].Success) { [int]$m.Groups[2].Value } else { 1 })
        for ($k = 0; $k -lt $count; $k++) { $added[$start + $k] = $true }
    }
    return $added
}

function Get-ChangedTargets {
    # 対象範囲ごとに、変更ファイルと追加行を返す（キー：リポジトリ相対パス、値：追加行の表。$null は全行が対象）
    #   Changed : HEAD からの変更（未追跡を含む）
    #   Staged  : ステージ済み
    #   Range   : BaseRef から HEAD まで（commit 済みのみ）
    #   Branch  : BaseRef から作業ツリーまで（commit 済み＋未 commit＋未追跡）
    #   BeforeAfter : 01_変更前 と 02_変更後 の比較（案件全体の変更。完了確認で使う）
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Scope, [string]$BaseRef)
    if ($Scope -eq 'BeforeAfter') { return (Get-BeforeAfterTargets -Root $Root) }
    $result = [ordered]@{}
    $listArgs = $null
    switch ($Scope) {
        'Staged'  { $listArgs = @('diff', '--cached', '--name-status', '--diff-filter=ACMR') }
        'Changed' { $listArgs = @('diff', 'HEAD', '--name-status', '--diff-filter=ACMR') }
        'Range'   { $listArgs = @('diff', '--name-status', '--diff-filter=ACMR', $BaseRef, 'HEAD') }
        'Branch'  { $listArgs = @('diff', '--name-status', '--diff-filter=ACMR', $BaseRef) }
    }
    foreach ($l in (& git -C $Root @listArgs)) {
        $parts = $l -split "`t"
        $rp = $parts[$parts.Count - 1]
        if ($parts[0] -eq 'A') { $result[$rp] = $null; continue }
        switch ($Scope) {
            'Staged'  { $result[$rp] = Get-AddedLines -Root $Root -RepoPath $rp -Staged }
            'Changed' { $result[$rp] = Get-AddedLines -Root $Root -RepoPath $rp }
            'Range'   { $result[$rp] = Get-AddedLines -Root $Root -RepoPath $rp -BaseRef $BaseRef }
            'Branch'  { $result[$rp] = Get-AddedLines -Root $Root -RepoPath $rp -BaseRef $BaseRef -WorkingTree }
        }
    }
    if ($Scope -eq 'Changed' -or $Scope -eq 'Branch') {
        foreach ($rp in (& git -C $Root ls-files --others --exclude-standard)) { $result[$rp] = $null }
    }
    return $result
}

function Get-BeforeDir { return $script:BeforeDir }
function Get-AfterDir { return $script:AfterDir }

function Get-BeforeAfterTargets {
    # 02_変更後 のファイルごとに、01_変更前 と比べて追加・変更された行を返す（キー：リポジトリ相対パス、値：行の表。$null は全行）
    #   01_変更前 にないファイル（新しく作ったファイル）は全行が対象。同じ内容のファイルは含めない
    param([Parameter(Mandatory)][string]$Root)
    $result = [ordered]@{}
    $after = Join-Path $Root $script:AfterDir
    if (-not (Test-Path -LiteralPath $after)) { return $result }
    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    foreach ($f in (Get-ChildItem -LiteralPath $after -Recurse -File)) {
        if ($f.Name -eq '.gitkeep') { continue }
        $rp = ($f.FullName.Substring($rootFull.Length + 1)) -replace '\\', '/'
        $ba = Get-BeforeAfterLines -Root $Root -RepoPath $rp
        if (-not $ba.HasBefore) { $result[$rp] = $null; continue }
        if ($ba.Lines.Count -gt 0) { $result[$rp] = $ba.Lines }
    }
    return $result
}

function Get-BeforeAfterLines {
    # 02_変更後 のファイルについて、01_変更前 と比べて変わった行を返す
    #   HasBefore : 01_変更前 に同じファイルがあるか（なければ新しく作ったファイル）
    #   Lines     : 変わった行の表（キー：行番号）
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$RepoPath)
    $rp = $RepoPath -replace '\\', '/'
    $prefix = $script:AfterDir + '/'
    if (-not (Get-PathKey $rp).StartsWith((Get-PathKey $prefix))) { return [pscustomobject]@{ IsAfter = $false; HasBefore = $false; Lines = $null } }
    $beforeRp = $script:BeforeDir + '/' + $rp.Substring($prefix.Length)
    if (-not (Test-Path -LiteralPath (Join-Path $Root $beforeRp) -PathType Leaf)) { return [pscustomobject]@{ IsAfter = $true; HasBefore = $false; Lines = $null } }
    $added = @{}
    $diff = & git -C $Root diff --no-index --no-color -U0 -- $beforeRp $rp 2>$null
    foreach ($l in $diff) {
        $m = [regex]::Match($l, '^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@')
        if (-not $m.Success) { continue }
        $start = [int]$m.Groups[1].Value
        $count = $(if ($m.Groups[2].Success) { [int]$m.Groups[2].Value } else { 1 })
        for ($k = 0; $k -lt $count; $k++) { $added[$start + $k] = $true }
    }
    return [pscustomobject]@{ IsAfter = $true; HasBefore = $true; Lines = $added }
}

function Limit-ToBeforeAfter {
    # 02_変更後 のファイルは、01_変更前 から変わった行だけを対象にする（コピーしただけの既存コードの違反を出さない）
    #   戻り値：Skip（対象にしない）と Added（対象の行。$null は全行）
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$RepoPath, $Added)
    $ba = Get-BeforeAfterLines -Root $Root -RepoPath $RepoPath
    if (-not $ba.HasBefore) { return [pscustomobject]@{ Skip = $false; Added = $Added } }
    if ($ba.Lines.Count -eq 0) { return [pscustomobject]@{ Skip = $true; Added = $null } }
    if ($null -eq $Added) { return [pscustomobject]@{ Skip = $false; Added = $ba.Lines } }
    $both = @{}
    foreach ($k in $Added.Keys) { if ($ba.Lines.ContainsKey($k)) { $both[$k] = $true } }
    if ($both.Count -eq 0) { return [pscustomobject]@{ Skip = $true; Added = $null } }
    return [pscustomobject]@{ Skip = $false; Added = $both }
}

function Get-SystemRoots {
    # 既存システムのソースの場所（.harness/config.json の systems。キー：システム名、値：フォルダ）
    #   値は "フォルダ" か { "path": "フォルダ", "lang": "cpp" }（EC と UI のように、場所も言語も違うシステムを並べて書ける）
    param([Parameter(Mandatory)][string]$Root)
    $roots = [ordered]@{}
    foreach ($s in (Get-SystemList $Root)) { $roots[$s.Name] = $s.Path }
    return $roots
}

function Get-SystemList {
    # 既存システムの一覧（Name、Path、Lang）。Lang は書いていなければ空
    param([Parameter(Mandatory)][string]$Root)
    $list = @()
    $config = Get-HarnessConfig $Root
    if ($config.systems) {
        foreach ($p in $config.systems.PSObject.Properties) {
            $v = $p.Value
            if ($v -is [string]) { $list += [pscustomobject]@{ Name = $p.Name; Path = $v; Lang = '' } }
            elseif ($v.path) { $list += [pscustomobject]@{ Name = $p.Name; Path = [string]$v.path; Lang = [string]$v.lang } }
        }
    }
    return ,$list
}

function Set-SystemConfig {
    # .harness/config.json の systems に、システムの場所（と言語）を書く。言語を省くと、同じ名前の既存の言語を引き継ぐ
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Path, [string]$Lang = '')
    $cfgFile = Join-Path $Root '.harness/config.json'
    $cfg = [ordered]@{}
    if (Test-Path -LiteralPath $cfgFile) {
        $cur = (Read-Utf8File $cfgFile) | ConvertFrom-Json
        foreach ($p in $cur.PSObject.Properties) { $cfg[$p.Name] = $p.Value }
    }
    $systems = [ordered]@{}
    if ($cfg.Contains('systems') -and $cfg['systems']) { foreach ($p in $cfg['systems'].PSObject.Properties) { $systems[$p.Name] = $p.Value } }
    if (-not $Lang -and $systems.Contains($Name) -and -not ($systems[$Name] -is [string]) -and $systems[$Name].lang) { $Lang = [string]$systems[$Name].lang }
    $full = $(if (Test-Path -LiteralPath $Path -PathType Container) { [System.IO.Path]::GetFullPath((Resolve-Path -LiteralPath $Path).ProviderPath) } else { [System.IO.Path]::GetFullPath($Path) })
    $p2 = ($full -replace '\\', '/')
    $systems[$Name] = $(if ($Lang) { [pscustomobject]@{ path = $p2; lang = $Lang } } else { $p2 })
    $cfg['systems'] = [pscustomobject]$systems
    New-Item -ItemType Directory -Path (Split-Path -Parent $cfgFile) -Force | Out-Null
    Write-Utf8File $cfgFile (([pscustomobject]$cfg) | ConvertTo-Json -Depth 5)
    return [pscustomobject]@{ Name = $Name; Path = $p2; Lang = $Lang; Exists = (Test-Path -LiteralPath $full -PathType Container) }
}

function Get-TeamScope {
    # チームの担当範囲の地図（汎用ナレッジの team/scope.json）。なければ $null
    #   { "team": "チーム名", "own": [パターン], "others": [{ "team": "…", "paths": [パターン] }], "exclude": [パターン] }
    #   パターンは「システム名/元の相対パス」に当てる。* は / を含まない任意の文字列、** は / を含む任意の文字列
    param([Parameter(Mandatory)][string]$Root)
    $shared = Get-SharedKnowledgeDir $Root
    if (-not $shared) { return $null }
    $f = Join-Path $shared 'team/scope.json'
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    return ((Read-Utf8File $f) | ConvertFrom-Json)
}

function ConvertTo-GlobRegex {
    param([Parameter(Mandatory)][string]$Pattern)
    $p = ($Pattern -replace '\\', '/').Trim()
    $rx = [regex]::Escape($p)
    $rx = $rx -replace '\\\*\\\*/', '(?:.*/)?'
    $rx = $rx -replace '\\\*\\\*', '.*'
    $rx = $rx -replace '\\\*', '[^/]*'
    $rx = $rx -replace '\\\?', '[^/]'
    return ('^' + $rx + '$')
}

function Get-ScopeClass {
    # ファイル（システム名/元の相対パス）が、チームの担当範囲のどこに入るか
    #   Class : exclude（対象外）/ other（他チーム）/ own（自チーム）/ unknown（地図にない）/ none（地図がない）
    #   Team  : other のときのチーム名
    param($Scope, [Parameter(Mandatory)][string]$File)
    $file = ($File -replace '\\', '/').Trim()
    if ($null -eq $Scope) { return [pscustomobject]@{ Class = 'none'; Team = $null } }
    foreach ($p in @($Scope.exclude)) { if ($p -and $file -match (ConvertTo-GlobRegex ([string]$p))) { return [pscustomobject]@{ Class = 'exclude'; Team = $null } } }
    foreach ($o in @($Scope.others)) {
        if (-not $o) { continue }
        foreach ($p in @($o.paths)) { if ($p -and $file -match (ConvertTo-GlobRegex ([string]$p))) { return [pscustomobject]@{ Class = 'other'; Team = [string]$o.team } } }
    }
    foreach ($p in @($Scope.own)) { if ($p -and $file -match (ConvertTo-GlobRegex ([string]$p))) { return [pscustomobject]@{ Class = 'own'; Team = [string]$Scope.team } } }
    return [pscustomobject]@{ Class = 'unknown'; Team = $null }
}

function Get-TargetFileList {
    # 対象ファイルの一覧（tasks/<案件ID>-files.md の表）を読む
    #   | ファイル | 種別 | 設計項目 | 理由 |  ファイルは「システム名/元の相対パス」、種別は 変更 / 追加
    param([Parameter(Mandatory)][string]$Path)
    $fm = Read-Frontmatter (Read-Utf8File $Path)
    $rows = @()
    $header = $null
    $lines = Get-TextLines $fm.Body
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $l = $lines[$i].Trim()
        if (-not $l.StartsWith('|')) { if ($header) { break }; continue }   # 最初の表（対象ファイル）だけを読む
        $cells = @($l.Trim('|').Split('|') | ForEach-Object { $_.Trim() })
        if (-not $header) { if ($cells[0] -eq 'ファイル') { $header = $cells }; continue }
        if ($cells[0] -match '^-+$') { continue }
        $row = @{}
        for ($c = 0; $c -lt $header.Count; $c++) { $row[$header[$c]] = $(if ($c -lt $cells.Count) { $cells[$c] } else { '' }) }
        $rows += [pscustomobject]@{ File = ($row['ファイル'] -replace '\\', '/' -replace '`', ''); Kind = $row['種別']; DesignIds = $row['設計項目']; Reason = $row['理由']; Line = $i + $fm.BodyStartLine }
    }
    return [pscustomobject]@{ Meta = $fm.Meta; Rows = $rows; HasTable = ($null -ne $header) }
}

function Invoke-CommandLine {
    # コマンド行を実行し、出力（標準出力＋標準エラー）の行と終了コードを返す。実行できなければ $null
    #   先頭の語（"…" で囲んでもよい）を実行ファイル、残りを引数とする
    param([Parameter(Mandatory)][string]$Command, [Parameter(Mandatory)][string]$WorkDir)
    $m = [regex]::Match($Command, '^\s*("([^"]+)"|(\S+))\s*(.*)$')
    $exe = $(if ($m.Groups[2].Success) { $m.Groups[2].Value } else { $m.Groups[3].Value })
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = $m.Groups[4].Value
    $psi.WorkingDirectory = $WorkDir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    try { $proc = [System.Diagnostics.Process]::Start($psi) } catch { return $null }
    $errTask = $proc.StandardError.ReadToEndAsync()
    $out = $proc.StandardOutput.ReadToEnd()
    $proc.WaitForExit()
    return [pscustomobject]@{ Lines = (Get-TextLines ($out + "`n" + $errTask.Result)); Code = $proc.ExitCode }
}

# ---------------------------------------------------------------- 設定と汎用ナレッジ

function Get-MainWorktreeRoot {
    # タスクの worktree から、元のリポジトリ（main worktree）のフォルダを返す。worktree でなければ $Root のまま
    param([Parameter(Mandatory)][string]$Root)
    $gcd = (& git -C $Root rev-parse --git-common-dir 2>$null | Select-Object -First 1)
    if (-not $gcd) { return $Root }
    if (-not [System.IO.Path]::IsPathRooted($gcd)) { $gcd = [System.IO.Path]::Combine($Root, $gcd) }
    $gcd = [System.IO.Path]::GetFullPath($gcd).TrimEnd('\', '/')
    if ((Split-Path -Leaf $gcd) -ne '.git') { return $Root }
    return (Split-Path -Parent $gcd)
}

function Get-HarnessSettingFile {
    # PCごとの設定ファイル（.harness/<名前>）の場所。Git に入れないので、タスクの worktree にはない。
    #   そのときは元のリポジトリのものを使う（worktree でも、既存システムの保護が効くように）
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Name)
    $f = Join-Path $Root ".harness/$Name"
    if (Test-Path -LiteralPath $f) { return $f }
    $main = Get-MainWorktreeRoot $Root
    if ($main -ne $Root) {
        $g = Join-Path $main ".harness/$Name"
        if (Test-Path -LiteralPath $g) { return $g }
    }
    return $f
}

function Get-HarnessConfig {
    # PCごとの設定（.harness/config.json）。なければ空のオブジェクト。タスクの worktree では元のリポジトリのもの
    param([Parameter(Mandatory)][string]$Root)
    $file = Get-HarnessSettingFile $Root 'config.json'
    if (-not (Test-Path -LiteralPath $file)) { return [pscustomobject]@{} }
    try { return ((Read-Utf8File $file) | ConvertFrom-Json) } catch { return [pscustomobject]@{} }
}

function Get-SharedKnowledgeDir {
    # 汎用ナレッジのフォルダ（設定がない、またはフォルダがなければ $null）
    param([Parameter(Mandatory)][string]$Root)
    $cfg = Get-HarnessConfig $Root
    $p = $cfg.sharedKnowledge
    if (-not $p) { return $null }
    if (-not [System.IO.Path]::IsPathRooted($p)) { $p = [System.IO.Path]::Combine((Split-Path -Parent (Split-Path -Parent (Get-HarnessSettingFile $Root 'config.json'))), $p) }
    $p = [System.IO.Path]::GetFullPath($p)
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { return $null }
    return $p.TrimEnd('\', '/')
}

function Get-KnowledgeRoots {
    # ナレッジの置き場所の一覧。案件（project、指摘IDは F-）と汎用（shared、指摘IDは G-）
    param([Parameter(Mandatory)][string]$Root)
    $roots = @([pscustomobject]@{ Scope = 'project'; Dir = (Join-Path $Root 'knowledge'); LintDir = (Join-Path $Root 'lint'); Prefix = 'F' })
    $shared = Get-SharedKnowledgeDir $Root
    if ($shared) { $roots += [pscustomobject]@{ Scope = 'shared'; Dir = $shared; LintDir = (Join-Path $shared 'lint'); Prefix = 'G' } }
    return ,$roots
}

function Get-AllFindingIds {
    # 案件と汎用の両方の指摘ID（キー：ID、値：ファイルのフルパス）
    param([Parameter(Mandatory)][string]$Root)
    $ids = @{}
    foreach ($r in (Get-KnowledgeRoots $Root)) {
        $found = Get-FindingIds (Join-Path $r.Dir 'findings')
        foreach ($k in $found.Keys) { $ids[$k] = $found[$k] }
    }
    return $ids
}

function Test-IsUnderPath {
    param([string]$Path, [string]$Dir)
    if (-not $Path -or -not $Dir) { return $false }
    try { $full = [System.IO.Path]::GetFullPath($Path) } catch { return $false }
    $a = ($full -replace '\\', '/').TrimEnd('/')
    $b = ($Dir -replace '\\', '/').TrimEnd('/')
    return ($a.Equals($b, [System.StringComparison]::OrdinalIgnoreCase) -or $a.StartsWith($b + '/', [System.StringComparison]::OrdinalIgnoreCase))
}

# ---------------------------------------------------------------- タスクの状態

$script:TaskStatuses = @('未着手', '実装中', '保留', '要確認', '完了')

function Get-TaskStatuses { return ,$script:TaskStatuses }

function Set-TaskStatusText {
    # tasks.md の本文で、指定タスクの「状態」を書き換えた文字列を返す（欄がなければ見出しの直後に追加する）
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][string]$TaskId, [Parameter(Mandatory)][string]$Status)
    return (Set-TaskFieldText -Text $Text -TaskId $TaskId -Field '状態' -Value $Status)
}

function Set-TaskFieldText {
    # tasks.md の本文で、指定タスクの1行の欄（- 欄: 値）を書き換えた文字列を返す
    #   欄がなければ追加する（状態は見出しの直後、ほかは状態の次）。-Value が空なら欄を消す
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][string]$TaskId, [Parameter(Mandatory)][string]$Field, [AllowEmptyString()][string]$Value)
    $nl = $(if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" })
    $lines = Get-TextLines $Text
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match ('^##\s+' + [regex]::Escape($TaskId) + '(\s|$)')) { $start = $i; break }
    }
    if ($start -lt 0) { throw "タスク $TaskId が見つかりません" }
    $end = $lines.Count
    for ($j = $start + 1; $j -lt $lines.Count; $j++) {
        if ($lines[$j] -match '^#{1,2}\s' -or $lines[$j].Trim() -eq '---') { $end = $j; break }
    }
    $list = New-Object System.Collections.ArrayList
    foreach ($l in $lines) { [void]$list.Add($l) }
    $at = -1; $statusAt = -1
    for ($j = $start + 1; $j -lt $end; $j++) {
        if ($list[$j] -match ('^\s*-\s*' + [regex]::Escape($Field) + '\s*[:：]')) { $at = $j }
        if ($list[$j] -match '^\s*-\s*状態\s*[:：]') { $statusAt = $j }
    }
    if ($at -ge 0) {
        if ($Value) { $list[$at] = "- ${Field}: $Value" } else { $list.RemoveAt($at) }
    } elseif ($Value) {
        $pos = $(if ($Field -ne '状態' -and $statusAt -ge 0) { $statusAt + 1 } else { $start + 1 })
        $list.Insert($pos, "- ${Field}: $Value")
    }
    return (@($list) -join $nl)
}

function Get-CurrentBranch {
    param([Parameter(Mandatory)][string]$Root)
    return ((& git -C $Root rev-parse --abbrev-ref HEAD 2>$null) | Select-Object -First 1)
}

function Get-TaskCommit {
    param([string]$Root, [string]$TaskId)
    $commit = & git -C $Root rev-parse --verify "refs/heads/task/$TaskId" 2>$null
    if ($LASTEXITCODE -eq 0) { return [string]$commit }
}

function Get-TaskReview {
    param([string]$Root, [string]$TaskId)
    $path = Join-Path $Root "tasks/reviews/$TaskId.md"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
    $fm = Read-Frontmatter (Read-Utf8File $path)
    $verdict = $fm.Meta['判定']
    if (-not $verdict) { $verdict = Get-Field (Get-TextLines $fm.Body) '判定' }
    return [pscustomobject]@{ Verdict = $verdict; Commit = [string]$fm.Meta['commit'] }
}

function Get-TaskWorktreePath {
    # タスクのブランチ task/<タスクID> の worktree のパス（なければ $null）
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$TaskId)
    $cur = $null
    foreach ($l in (& git -C $Root worktree list --porcelain)) {
        if ($l -match '^worktree (.+)$') { $cur = $Matches[1] }
        elseif ($l -eq "branch refs/heads/task/$TaskId") { return $cur }
    }
    return $null
}

function Write-TaskWorktreeInfo {
    param([string]$Root, [string]$Worktree, $Task, [string]$TasksPath, [string]$Release)
    $info = [pscustomobject]@{
        taskId         = $Task.Id
        title          = $Task.Title
        tasksFile      = ConvertTo-RepoPath $TasksPath $Root
        files          = @($Task.Files | ForEach-Object { ConvertTo-RepoPath $_ $Root })
        escalationFile = "tasks/escalations/$($Task.Id).md"
        baseBranch     = $Release
    }
    Write-Utf8File (Join-Path $Worktree '.harness/current-task.json') ($info | ConvertTo-Json -Depth 4)
}

function Update-TaskWorktreeForDesign {
    param([string]$Root, $Task, [string]$TasksPath, [string]$Release)
    $worktree = Get-TaskWorktreePath $Root $Task.Id
    if (-not $worktree -or -not (Test-Path -LiteralPath $worktree -PathType Container)) { return }
    $needsSource = $false
    $after = (Get-AfterDir) + '/'
    foreach ($file in $Task.Files) {
        $path = ConvertTo-RepoPath $file $Root
        if (-not $path -or -not $path.StartsWith($after, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $before = (Get-BeforeDir) + '/' + $path.Substring($after.Length)
        foreach ($copy in @($path, $before)) {
            & git -C $Root cat-file -e "${Release}:$copy" 2>$null
            if ($LASTEXITCODE -ne 0) { continue }
            & git -C $worktree cat-file -e "HEAD:$copy" 2>$null
            if ($LASTEXITCODE -ne 0) { $needsSource = $true; break }
        }
        if ($needsSource) { break }
    }
    if ($needsSource) {
        & git -C $worktree rev-parse -q --verify MERGE_HEAD | Out-Null
        if ($LASTEXITCODE -eq 0) { throw "進行中の merge を片付けてから再確認してください：$worktree" }
        if (@(& git -C $worktree status --porcelain).Count -gt 0) {
            throw "最新のコピーを取り込むには worktree の作業中の変更を先に記録してください：$worktree"
        }
        & git -C $worktree merge --no-edit $Release 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) {
            & git -C $worktree merge --abort 2>&1 | Out-Null
            throw "最新のコピーを取り込めませんでした。worktree で $Release との競合を解消してから再確認してください：$worktree"
        }
    }
    Write-TaskWorktreeInfo -Root $Root -Worktree $worktree -Task $Task -TasksPath $TasksPath -Release $Release
}

function Add-TaskMetricsRow {
    # タスクの worktree の .harness/metrics.json を読み、tasks/metrics/<案件ID>.csv に1行追加する
    # 追加した CSV のリポジトリ相対パスを返す（記録がなければ $null）
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$ProjectId, [Parameter(Mandatory)][string]$TaskId, [Parameter(Mandatory)][string]$Status)
    $wt = Get-TaskWorktreePath -Root $Root -TaskId $TaskId
    if (-not $wt) { return $null }
    $mf = Join-Path $wt '.harness/metrics.json'
    if (-not (Test-Path -LiteralPath $mf)) { return $null }
    $m = (Read-Utf8File $mf) | ConvertFrom-Json
    $rel = "tasks/metrics/$ProjectId.csv"
    $csv = Join-Path $Root $rel
    $text = $(if (Test-Path -LiteralPath $csv) { (Read-Utf8File $csv).TrimEnd() } else { 'task,status,attempts,first_pass_attempt,passed,recorded_at' })
    $first = $(if ($m.passedAt) { [string]$m.passedAt } else { '' })
    $row = '{0},{1},{2},{3},{4},{5}' -f $TaskId, $Status, $m.attempts, $first, $(if ($m.passedAt) { 'true' } else { 'false' }), (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
    Write-Utf8File $csv ($text + "`n" + $row + "`n")
    return $rel
}

function Get-ReleaseBranch {
    # 案件の統合ブランチ名（release/<案件ID>）
    param([Parameter(Mandatory)][string]$ProjectId)
    return "release/$ProjectId"
}

# ---------------------------------------------------------------- フック

# ファイルを編集するツール名（Copilot CLI / Copilotハーネス）
# Copilot（CLI、VS Code の Copilot の実行環境）の名前に加えて、VS Code の Local の実行環境の名前も受ける
$script:FileEditTools = @('create', 'edit', 'str_replace_editor', 'apply_patch', 'write', 'Write', 'Edit', 'MultiEdit',
    'create_file', 'replace_string_in_file', 'multi_replace_string_in_file', 'insert_edit_into_file', 'edit_file')
$script:ShellTools = @('bash', 'powershell', 'Bash', 'PowerShell', 'shell', 'run_in_terminal')

function Read-HookPayload {
    # 標準入力の JSON を読み、ツール名・引数・作業ディレクトリをそろえて返す
    #   camelCase（preToolUse）と snake_case（PreToolUse）の両方に対応する
    param([AllowEmptyString()][string]$Raw)
    $p = $null
    try { $p = $Raw | ConvertFrom-Json } catch { }
    if ($null -eq $p) { return $null }
    $name = $p.toolName; if (-not $name) { $name = $p.tool_name }
    $toolArgs = $p.toolArgs; if ($null -eq $toolArgs) { $toolArgs = $p.tool_input }
    if ($toolArgs -is [string]) {
        try { $toolArgs = $toolArgs | ConvertFrom-Json } catch { }
    }
    $cwd = $p.cwd; if (-not $cwd) { $cwd = (Get-Location).ProviderPath }
    return [pscustomobject]@{ ToolName = [string]$name; ToolArgs = $toolArgs; Cwd = [string]$cwd; Raw = $p }
}

function Test-IsFileEditTool { param([string]$Name) return ($script:FileEditTools -contains $Name) }
function Test-IsShellTool { param([string]$Name) return ($script:ShellTools -contains $Name) }

function Get-PatchPaths {
    # パッチ形式の文字列から対象ファイルのパスを取り出す
    param([AllowEmptyString()][string]$Text)
    $paths = @()
    foreach ($m in [regex]::Matches($Text, '(?m)^\*\*\* (?:Add|Update|Delete) File:\s*(.+?)\s*$')) { $paths += $m.Groups[1].Value }
    foreach ($m in [regex]::Matches($Text, '(?m)^\*\*\* Move to:\s*(.+?)\s*$')) { $paths += $m.Groups[1].Value }
    foreach ($m in [regex]::Matches($Text, '(?m)^(?:\+\+\+|---) (?:[ab]/)?(\S.*?)\s*$')) {
        if ($m.Groups[1].Value -ne '/dev/null') { $paths += $m.Groups[1].Value }
    }
    return ,$paths
}

function Get-ToolArgPaths {
    # ツール引数から、編集対象のファイルパスを集める（引数の形が分からなくても拾えるように再帰的に探す）
    param($ToolArgs)
    $paths = New-Object System.Collections.ArrayList
    $walk = $null
    $walk = {
        param($node, $key)
        if ($null -eq $node) { return }
        if ($node -is [string]) {
            if ($key -match '^(path|paths|file|files|file_?path|filepath|filename|target_?file|new_?path|old_?path)$') { [void]$paths.Add($node) }
            elseif ($node -match '\*\*\* Begin Patch' -or $node -match '(?m)^\+\+\+ ') { foreach ($x in (Get-PatchPaths $node)) { [void]$paths.Add($x) } }
            return
        }
        if ($node -is [System.Collections.IEnumerable] -and -not ($node -is [System.Collections.IDictionary])) {
            foreach ($item in $node) { & $walk $item $key }
            return
        }
        if ($node -is [System.Management.Automation.PSCustomObject]) {
            foreach ($prop in $node.PSObject.Properties) { & $walk $prop.Value $prop.Name }
        }
    }
    & $walk $ToolArgs ''
    return ,@($paths | Select-Object -Unique)
}

function Get-ToolCommand {
    # シェル系ツールのコマンド文字列を返す
    param($ToolArgs)
    if ($ToolArgs -is [string]) { return $ToolArgs }
    if ($null -eq $ToolArgs) { return '' }
    foreach ($k in @('command', 'cmd', 'script', 'input')) {
        $v = $ToolArgs.$k
        if ($v) { return [string]$v }
    }
    return ''
}

Export-ModuleMember -Function *
