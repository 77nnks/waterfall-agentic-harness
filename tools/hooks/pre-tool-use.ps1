<#
.SYNOPSIS
  Copilot の preToolUse フック。最小限の2つだけを止める。

.DESCRIPTION
  標準入力でツール呼び出しの JSON を受け取り、止める場合は次の JSON を標準出力に返す。
    {"permissionDecision":"deny","permissionDecisionReason":"理由"}
  止めない場合は {} を返す（判断しない。通常の許可確認に進む）。

  止めるもの
    1. 元のソースを守る：既存システムのソース（.harness/config.json の systems）と 01_変更前 の編集・書き込み
    2. 担当の範囲を守る
       - タスクの worktree（.harness/current-task.json がある）で、「修正するファイル」以外の編集
       - -Agent を付けて呼ばれたとき、そのエージェントが編集してよい場所以外の編集
           planner  : tasks/、knowledge/inbox/、knowledge/projects/（ただし tasks/reviews/ は除く）
           reviewer : tasks/reviews/
           operator : .harness/（ほかはスクリプトが書く）
    3. operator（人の依頼で操作する役）のシェルは、ハーネスのスクリプト（tools/*.ps1）を1つ実行するコマンドだけを通す
  それ以外（Web、git の操作、スクリプトの実行など）は止めない。

  .harness/config.json に "hookLog": true を書くと、受け取った入力を .harness/hook-log.jsonl に記録する（タスクの worktree からの分も、元のリポジトリに残す）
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
    operator = @('.harness/')
}
# エージェントごとに、編集できる範囲の中でも止める場所
$AgentExcludes = @{
    planner = @('tasks/reviews/')
}

$ProtectedRules = @(
    @{ Pattern = '^01_変更前/'; Reason = '01_変更前 は既存システムのコピーです。修正は 02_変更後 で行います。' }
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
        # タスクの worktree は統合のあとで消えるので、記録は元のリポジトリに残す（cwd で、どの worktree からかが分かる）
        $logDir = Join-Path (Get-MainWorktreeRoot $root) '.harness'
        if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        [System.IO.File]::AppendAllText((Join-Path $logDir 'hook-log.jsonl'), $line + "`n", (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}
$systemRoots = Get-SystemRoots $root

# ---------------------------------------------------------------- ファイル編集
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
            foreach ($prefix in $AgentScopes[$Agent]) { if ((Get-PathKey $rp).StartsWith((Get-PathKey $prefix))) { $ok = $true } }
            if ($AgentExcludes.ContainsKey($Agent)) {
                foreach ($prefix in $AgentExcludes[$Agent]) { if ((Get-PathKey $rp).StartsWith($prefix)) { $ok = $false } }
            }
            $hint = $(if ($Agent -eq 'operator') { '設計書などは決まったスクリプトで書きます' } else { 'レビュー結果は reviewer が書きます' })
            if (-not $ok) { Out-Deny ("$Agent が編集できるのは " + ($AgentScopes[$Agent] -join '、') + " だけです（$rp は編集できません。$hint）。") }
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

# ---------------------------------------------------------------- シェル（元のソースへの書き込みだけを止める）
if (Test-IsShellTool $tool) {
    $cmd = Get-ToolCommand $payload.ToolArgs
    if (-not $cmd) { Out-NoDecision }
    $c = $cmd -replace '\\', '/'
    if ($Agent -eq 'operator') {
        # 依頼に書かれたスクリプトだけを実行する。つなげたコマンドや、ほかのコマンドは通さない
        $bare = (($c.Trim() -replace "'[^']*'", "''") -replace '"[^"]*"', '""')   # 引用符の中（-System の | など）は見ない
        $one = ($bare -notmatch '[;|`\n]|&&|\|\||\$\(')
        $isScript = ($c.Trim() -match '^(&\s*)?((pwsh|powershell)(\.exe)?\s+(-\w+(\s+(Bypass|RemoteSigned|Unrestricted))?\s+)*-File\s+)?["'']?(\./|\S*/)?tools/[A-Za-z-]+\.ps1["'']?(\s|$)')
        if (-not ($one -and $isScript)) { Out-Deny 'operator が実行できるのは、依頼に書かれたハーネスのスクリプト（tools/*.ps1）を1つずつだけです。ほかの操作は人に確かめてください。' }
    }
    $writeVerb = '(>|\bSet-Content\b|\bAdd-Content\b|\bOut-File\b|\bNew-Item\b|\bRemove-Item\b|\bMove-Item\b|\bCopy-Item\b|\bRename-Item\b|\brm\b|\bmv\b|\bcp\b|\btee\b|\bsed\s+-i|\bdel\b|\bgit\s+(rm|mv|checkout|restore)\b|WriteAllText|WriteAllLines)'
    foreach ($sysName in $systemRoots.Keys) {
        $sp = [regex]::Escape(([string]$systemRoots[$sysName] -replace '\\', '/'))
        if ($c -match $sp -and $c -match $writeVerb) { Out-Deny "このコマンドは、既存システム（$sysName）のソースを書き換える可能性があります。既存システムは読むだけです。" }
    }
    if ($c -match '01_変更前/' -and $c -match $writeVerb) { Out-Deny 'このコマンドは、01_変更前（既存システムのコピー）を書き換える可能性があります。修正は 02_変更後 で行います。' }
    Out-NoDecision
}

Out-NoDecision
