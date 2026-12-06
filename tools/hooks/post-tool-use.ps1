<#
.SYNOPSIS
  Copilot の postToolUse フック。編集されたファイルをその場でチェックし、問題があればエージェントに伝える。

.DESCRIPTION
  編集は取り消せないので、止めるのではなく additionalContext で修正を促す。
    - tasks/*-it.md       : tools/check-it.ps1（結合テスト項目）
    - tasks/*.md          : tools/check-tasks.ps1（-complete.md は対象外）
    - knowledge/projects/ : tools/lint-findings.ps1
    - C/C++/C# のソース   : tools/lint/run-lint.ps1（編集したファイルだけ）
  問題がなければ {} を返す。
#>
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../lib/Harness.psm1') -Force
Set-Utf8Console

function Out-NoContext { Write-StdoutUtf8 '{}'; exit 0 }

$payload = Read-HookPayload (Read-StdinUtf8)
if ($null -eq $payload -or -not (Test-IsFileEditTool $payload.ToolName)) { Out-NoContext }
$root = Get-RepoRoot $payload.Cwd
$tools = Join-Path $root 'tools'
$messages = @()

function Invoke-Check {
    param([string]$Script, [hashtable]$Params)
    $out = & $Script @Params -AsJson 2>$null
    try { return (($out | Out-String) | ConvertFrom-Json) } catch { return $null }
}

foreach ($p in (Get-ToolArgPaths $payload.ToolArgs)) {
    $rp = ConvertTo-RepoPath $p $root
    if (-not $rp) { continue }
    $full = Join-Path $root $rp
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }

    if ($rp -match '^tasks/[^/]+-it\.md$') {
        $r = Invoke-Check (Join-Path $tools 'check-it.ps1') @{ Path = $full; Root = $root }
        if ($r -and -not $r.ok) { $messages += "$rp のチェックでエラーがあります。直してください：`n- " + (@($r.errors) -join "`n- ") }
    } elseif ($rp -match '^tasks/[^/]+-complete\.md$') {
        # 完了確認の結果（人が check-complete.ps1 -Report で作る）は対象外
    } elseif ($rp -match '^tasks/[^/]+\.md$') {
        $r = Invoke-Check (Join-Path $tools 'check-tasks.ps1') @{ Path = $full; Root = $root }
        if ($r -and -not $r.ok) { $messages += "$rp のチェックでエラーがあります。直してください：`n- " + (@($r.errors) -join "`n- ") }
    } elseif ($rp -match '^knowledge/projects/[^/]+\.md$') {
        $r = Invoke-Check (Join-Path $tools 'lint-findings.ps1') @{ Path = $full; Root = $root }
        if ($r -and -not $r.ok) { $messages += "$rp の書き方にエラーがあります。直してください：`n- " + (@($r.errors) -join "`n- ") }
    } elseif ($rp -match '\.(c|cc|cpp|cxx|h|hh|hpp|hxx|cs)$') {
        $r = Invoke-Check (Join-Path $tools 'lint/run-lint.ps1') @{ Scope = 'Files'; Files = @($full); Root = $root }
        if ($r -and @($r.violations).Count -gt 0) {
            $lines = @($r.violations | ForEach-Object { "$($_.path):$($_.line) [$($_.rule)] $($_.message)" })
            $messages += "Lintの新しい違反があります。直してください：`n- " + ($lines -join "`n- ")
        }
    }
}

if ($messages.Count -eq 0) { Out-NoContext }
Write-StdoutUtf8 (@{ additionalContext = ($messages -join "`n`n") } | ConvertTo-Json -Compress)
exit 0
