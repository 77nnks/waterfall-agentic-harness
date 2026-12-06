<#
.SYNOPSIS
  Copilot の preToolUse フック。エージェントが触ってはいけないファイルの編集と、危険な操作を止める。

.DESCRIPTION
  標準入力でツール呼び出しの JSON を受け取り、止める場合は次の JSON を標準出力に返す。
    {"permissionDecision":"deny","permissionDecisionReason":"理由"}
  止めない場合は {} を返す（判断しない。通常の許可確認に進む）。

  止めるもの
    1. 人だけが変更するファイル（ナレッジ本体、汎用ナレッジ、設計書、フック自体）と、
       変更しないファイル（01_変更前、既存システムのソース＝.harness/config.json の systems）の編集
    2. タスクの worktree（.harness/current-task.json がある）で、「修正するファイル」以外の編集
    3. シェルからの次の操作
       - 上の1のファイルへの書き込み
       - tools/approve-design.ps1・apply-knowledge.ps1・apply-team-profile.ps1・record-impact.ps1 の実行、main への merge（check-complete.ps1 -Merge）（人が行う）
       - フックを無効にする操作（--no-verify、core.hooksPath の変更など）
    4. -Agent を付けて呼ばれたとき（エージェントごとのフック）、そのエージェントが編集してよい場所以外の編集
       planner  : tasks/、knowledge/inbox/、knowledge/projects/（ただし tasks/reviews/ は除く）
       reviewer : tasks/reviews/
    レビュー結果（tasks/reviews/）は reviewer だけ、完了確認の結果（tasks/*-complete.md）は人のスクリプトだけが書く。
    これで、レビューの合格や完了をエージェントが自分で書けないようにしている。

  .harness/config.json に "hookLog": true を書くと、受け取った入力を .harness/hook-log.jsonl に記録する
  （ツールの引数の形を実機で確認するため）。
#>
param([string]$Agent)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../lib/Harness.psm1') -Force
Set-Utf8Console

function Out-Deny {
    param([string]$Reason)
    Write-StdoutUtf8 (@{ permissionDecision = 'deny'; permissionDecisionReason = $Reason } | ConvertTo-Json -Compress)
    exit 0
}
function Out-NoDecision { Write-StdoutUtf8 '{}'; exit 0 }

$AgentScopes = @{
    planner  = @('tasks/', 'knowledge/inbox/', 'knowledge/projects/')
    reviewer = @('tasks/reviews/')
}
# エージェントごとに、編集できる範囲の中でも止める場所
$AgentExcludes = @{
    planner = @('tasks/reviews/')
}

$ProtectedRules = @(
    @{ Pattern = '^knowledge/(findings|cases)/'; Reason = 'ナレッジ本体は、承認後に人が tools/apply-knowledge.ps1 で反映します。取り込みたい内容は knowledge/inbox/ に提案してください。' }
    @{ Pattern = '^knowledge/rejected\.md$'; Reason = '却下の記録は tools/apply-knowledge.ps1 だけが更新します。' }
    @{ Pattern = '^docs/design/'; Reason = '設計書は人が書きます。気づいた点は点検結果として報告してください。' }
    @{ Pattern = '^01_変更前/'; Reason = '01_変更前 は既存システムのコピーです。修正は 02_変更後 で行います。' }
    @{ Pattern = '^tasks/[^/]+-complete\.md$'; Reason = '完了確認の結果は、人が tools/check-complete.ps1 -Report で作ります。' }
    @{ Pattern = '^(\.github/hooks|tools/hooks|\.githooks|tools/githooks)/'; Reason = 'フックはエージェントからは変更できません。' }
    @{ Pattern = '^\.github/instructions/team\.instructions\.md$'; Reason = 'チームの instructions は汎用ナレッジの地図から作られます。直したい点は knowledge/inbox/ に地図の下書き（team-scope-draft.json、team-features-draft.md）として出してください。' }
)

$raw = Read-StdinUtf8
$payload = Read-HookPayload $raw
if ($null -eq $payload) { Out-NoDecision }
$root = Get-RepoRoot $payload.Cwd
$tool = $payload.ToolName
$config = Get-HarnessConfig $root
if ($config.hookLog -eq $true) {
    try {
        $line = (@{ time = (Get-Date -Format o); hook = 'preToolUse'; agent = $Agent; payload = $payload.Raw } | ConvertTo-Json -Compress -Depth 10)
        [System.IO.File]::AppendAllText((Join-Path $root '.harness/hook-log.jsonl'), $line + "`n", (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}
$sharedDir = Get-SharedKnowledgeDir $root
$systemRoots = Get-SystemRoots $root

# ---------------------------------------------------------------- ファイル編集
# ---------------------------------------------------------------- 外部への通信（Web のツール）
# 客先のソースが外に出る経路をふさぐ。モデルとの通信には影響しない
if ($tool -match '(?i)(web|fetch|url|browser|http)') {
    Out-Deny '外部への通信（Web へのアクセス）はできません。必要な情報は人に依頼してください。'
}

if (Test-IsFileEditTool $tool) {
    $paths = Get-ToolArgPaths $payload.ToolArgs
    if ($paths.Count -eq 0) {
        [Console]::Error.WriteLine("pre-tool-use: $tool の引数から編集対象のパスを取り出せませんでした")
        Out-NoDecision
    }
    $taskFile = Join-Path $root '.harness/current-task.json'
    $task = $null
    if (Test-Path -LiteralPath $taskFile) { $task = (Read-Utf8File $taskFile) | ConvertFrom-Json }

    foreach ($p in $paths) {
        $abs = $(if ([System.IO.Path]::IsPathRooted($p)) { $p } else { [System.IO.Path]::Combine($root, $p) })
        if ($sharedDir -and (Test-IsUnderPath $abs $sharedDir)) {
            Out-Deny '汎用ナレッジは、承認後に人が tools/apply-knowledge.ps1 で反映します。取り込みたい内容は knowledge/inbox/ に提案してください。'
        }
        foreach ($sysName in $systemRoots.Keys) {
            if (Test-IsUnderPath $abs $systemRoots[$sysName]) { Out-Deny "既存システム（$sysName）のソースは読むだけです。修正は 02_変更後 のコピーで行います。" }
        }
        $rp = ConvertTo-RepoPath $p $root
        if ($null -eq $rp) { continue }   # リポジトリの外（一時ファイルなど）
        foreach ($r in $ProtectedRules) {
            if ($rp -match $r.Pattern) { Out-Deny "$rp は編集できません。$($r.Reason)" }
        }
        if ($Agent -and $AgentScopes.ContainsKey($Agent)) {
            $ok = $false
            foreach ($prefix in $AgentScopes[$Agent]) { if ((Get-PathKey $rp).StartsWith($prefix)) { $ok = $true } }
            if ($AgentExcludes.ContainsKey($Agent)) {
                foreach ($prefix in $AgentExcludes[$Agent]) { if ((Get-PathKey $rp).StartsWith($prefix)) { $ok = $false } }
            }
            if (-not $ok) { Out-Deny ("$Agent が編集できるのは " + ($AgentScopes[$Agent] -join '、') + " だけです（$rp は編集できません。レビュー結果は reviewer が書きます）。") }
        }
        if ($task) {
            $allowed = @{}
            foreach ($f in @($task.files) + @($task.escalationFile)) { if ($f) { $allowed[(Get-PathKey $f)] = $true } }
            if (-not $allowed.ContainsKey((Get-PathKey $rp))) {
                Out-Deny ("$rp はタスク $($task.taskId) の「修正するファイル」にありません。" +
                    "同時に動いている別のタスクが修正している可能性があります。編集せずに止まり、タスクの分け直しが必要な理由を報告してください。")
            }
        }
    }
    Out-NoDecision
}

# ---------------------------------------------------------------- シェル
if (Test-IsShellTool $tool) {
    $cmd = Get-ToolCommand $payload.ToolArgs
    if (-not $cmd) { Out-NoDecision }
    $c = $cmd -replace '\\', '/'
    if ($c -match 'apply-knowledge') { Out-Deny 'ナレッジの反映（tools/apply-knowledge.ps1）は、提案を判定した人が実行します。' }
    if ($c -match 'approve-design') { Out-Deny '設計の承認（tools/approve-design.ps1）は人が行います。点検の結果を報告してください。' }
    if ($c -match 'apply-team-profile') { Out-Deny 'チームの地図の反映（tools/apply-team-profile.ps1）は、下書きを確認した人が実行します。下書きは knowledge/inbox/ に置いてください。' }
    if ($c -match 'record-impact') { Out-Deny '影響調査の記録（tools/record-impact.ps1）は、完了確認で main に merge したときに残ります。' }
    if ($c -match 'build-team-instructions') { Out-Deny 'チームの instructions は、まとめ役と tools/apply-team-profile.ps1 が作り直します。' }
    if ($c -match 'run-project') { Out-Deny 'まとめ役（tools/run-project.ps1）は人が実行します。' }
    if ($c -match 'check-complete' -and $c -match '-Merge') { Out-Deny 'main への merge（tools/check-complete.ps1 -Merge）は人が実行します。完了確認の結果だけを報告してください。' }
    if ($c -match '--no-verify|core\.hooksPath|HARNESS_ALLOW_|disableAllHooks') { Out-Deny 'フックを無効にする操作はできません。' }
    # 外部への通信（客先のソースが外に出る経路をふさぐ）
    $netCmd = '(?i)(\bcurl\b|\bwget\b|Invoke-WebRequest|Invoke-RestMethod|\biwr\b|\birm\b|Start-BitsTransfer|Net\.WebClient|HttpClient|\bssh\b|\bscp\b|\bsftp\b|\bftp\b|\bnc\b|Send-MailMessage|\bgit\b[^|;&]*\s(push|fetch|pull|clone|ls-remote|remote\s+add)\b)'
    if ($c -match $netCmd) { Out-Deny '外部への通信（curl、Invoke-WebRequest、git push など）はできません。必要な情報は人に依頼してください。' }
    # planner と reviewer は commit しない（まとめ役が commit する。同時に commit すると衝突する）
    if (($Agent -eq 'planner' -or $Agent -eq 'reviewer') -and $c -match '(?i)\bgit\b[^|;&]*\s(commit|merge|rebase|reset|stash|cherry-pick|revert|switch|checkout)\b') {
        Out-Deny "$Agent は commit やブランチの操作をしません。書いたファイルは、まとめ役（または人）が commit します。"
    }
    $writeVerb = '(>|\bSet-Content\b|\bAdd-Content\b|\bOut-File\b|\bNew-Item\b|\bRemove-Item\b|\bMove-Item\b|\bCopy-Item\b|\bRename-Item\b|\brm\b|\bmv\b|\bcp\b|\btee\b|\bsed\s+-i|\bdel\b|\bgit\s+(rm|mv|checkout|restore)\b|WriteAllText|WriteAllLines)'
    $protectedInCmd = '(01_変更前/|knowledge/(findings|cases)/|knowledge/rejected\.md|docs/design/|\.github/hooks/|tools/hooks/|\.githooks/|tools/githooks/)'
    if ($sharedDir) {
        $sd = [regex]::Escape(($sharedDir -replace '\\', '/'))
        if ($c -match $sd -and $c -match $writeVerb) { Out-Deny 'このコマンドは、汎用ナレッジを書き換える可能性があります。' }
    }
    foreach ($sysName in $systemRoots.Keys) {
        $sp = [regex]::Escape(([string]$systemRoots[$sysName] -replace '\\', '/'))
        if ($c -match $sp -and $c -match $writeVerb) { Out-Deny "このコマンドは、既存システム（$sysName）のソースを書き換える可能性があります。既存システムは読むだけです。" }
    }
    if ($c -match $protectedInCmd -and $c -match $writeVerb) {
        Out-Deny 'このコマンドは、人だけが変更するファイル（ナレッジ本体、設計書、フック）を書き換える可能性があります。'
    }
    Out-NoDecision
}

Out-NoDecision
