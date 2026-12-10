<#
.SYNOPSIS
  まとめ役：設計の承認の後から、影響調査・コピー・計画・実装・レビュー・統合までを自動で進める。

.DESCRIPTION
  人は設計書を承認したら、統合ブランチ release/<案件ID> でこのスクリプトを1回実行する。
  エージェントは Copilot CLI（非対話）で呼び出す。止まった所から再実行すれば、続きから進む。

    0. 設計の変更 : tools/sync-design.ps1 -Mark で、承認後に変わった設計項目のタスクを「要確認」にする。
                    承認し直された項目の要確認のタスクは、planner に見直させる（design-change の依頼）
    1. 影響調査   : 承認済みの設計項目のうち、対象ファイルの一覧（tasks/<案件ID>-files.md）にない項目を planner に調べさせる
    2. コピー     : tools/copy-sources.ps1 で 01_変更前 / 02_変更後 にコピーする
    3. 計画       : tools/check-tasks.ps1 が通らなければ planner にタスク分解させる（2回まで）
    4. 結合テスト : 結合テスト項目が作成済みでなければ planner に作らせる（2回まで。通らなくても実装は進める）
  エージェントへの依頼は、チャットと同じ .github/skills/<工程>/SKILL.md の文面を使う（チャットでも自動でも同じ指示になる）。
  実行中は .harness/run-project.lock を置き、同じ案件でまとめ役を二重に動かしたり、チャットの save-step.ps1 で commit したりするのを止める。
  仕様が出そろう前でも、承認済みの設計項目から進められる（設計項目ごとの承認：tools/approve-design.ps1）。
    5. 実装と統合 : 次をタスクがなくなるまで繰り返す
         - tools/schedule-tasks.ps1 -CreateWorktrees で、実行できるタスクの worktree を作る
         - implementer を全タスク同時に動かす（同時実行数の上限なし）
         - reviewer を全タスク同時に動かす。差し戻しは implementer に直させ、2回まで（-MaxFixes）
         - 合格したタスクを tools/integrate-tasks.ps1 で統合する
       次のときは、そのタスクを「保留」にしてエスカレーション票を残し、ほかのタスクは続ける
         - implementer がエスカレーション票を書いた（機械チェックが3回で通らない）
         - implementer が commit しなかった
         - 差し戻しを2回直しても合格しない、またはレビューの判定が「人に確認」
    6. 最後に完了確認（tools/check-complete.ps1）の結果と、人がすることを表示する。main への merge は人が行う

  エージェントが失敗（終了コードが 0 以外、または時間切れ）して、何も変わっていなければ、
  少し待って（既定 60 秒）同じ依頼を1回だけやり直す（利用の制限や通信のエラーに備える）。それでもだめなら保留にする。

  保留のタスクを直したら、-Retry にタスクIDを指定して再実行する。状態を「実装中」に戻し、差し戻しの回数、
  古いレビュー結果、エスカレーション票を片付けてから続きを進める（人が直した commit はレビューに回る）。

  エージェントの呼び出しは tasks/metrics/<案件ID>-agents.csv に記録する（tools/report-metrics.ps1 で集計）。
  呼び出し方は .harness/config.json の agent で変えられる（既定は次のとおり）。
    "agent": { "command": "copilot", "args": ["-p", "{prompt}", "--agent", "{agent}", "--allow-all", "-s", "--no-ask-user"],
               "timeoutMinutes": 60, "retryWaitSeconds": 60, "maxParallel": 0 }
    maxParallel は同時に動かすエージェントの数の上限（0 は上限なし）。利用の制限で一斉に失敗するときに絞る。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/run-project.ps1 -Path tasks/P-2026-07.md
.EXAMPLE
  # 保留の T-003 を直したあと、再開する
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/run-project.ps1 -Path tasks/P-2026-07.md -Retry T-003
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Root,
    [int]$MaxFixes = 2,
    [int]$MaxPlanAttempts = 2,
    [string[]]$Retry = @()
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot (Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))) }
$Path = [System.IO.Path]::GetFullPath($Path)

$parsed = Get-TaskList $Path
$projectId = $parsed.Meta['project']
$designRel = $parsed.Meta['design']
$release = Get-ReleaseBranch $projectId
$tasksRel = "tasks/$projectId.md"
$filesRel = "tasks/$projectId-files.md"
$itRel = "tasks/$projectId-it.md"
$before = Get-BeforeDir
$after = Get-AfterDir

function Write-Step { param([string]$Text) Write-Output ''; Write-Output "■ $Text" }

# ---------------------------------------------------------------- 前提の確認
if (-not $projectId) { Write-Output "エラー: $tasksRel の frontmatter に project がありません。"; exit 1 }
$running = Get-OrchestratorLock $Root
if ($running) { Write-Output "エラー: まとめ役がすでに動いています（プロセス $($running.pid)、$($running.time) 開始）。終わってから実行してください。"; exit 1 }
if ((Get-CurrentBranch $Root) -ne $release) { Write-Output "エラー: 統合ブランチ $release で実行してください。"; exit 1 }
if (-not $designRel -or -not (Test-Path -LiteralPath (Join-Path $Root $designRel))) { Write-Output "エラー: 設計書 $designRel がありません。"; exit 1 }
$approvedCount = @((Get-DesignInfo (Join-Path $Root $designRel)).Sections | Where-Object { $_.Id -match '^DD-' -and $_.Approval -eq '承認済み' }).Count
if ($approvedCount -eq 0) { Write-Output "注意: 設計書 $designRel に承認済みの詳細設計（DD-）がないため、進めるものがありません。人が確認して /harness-approve で承認してから実行してください。"; exit 0 }
$dirty = @(& git -C $Root status --porcelain --untracked-files=no)
if ($dirty.Count -gt 0) { Write-Output 'エラー: commit していない変更があります。commit してから実行してください。'; exit 1 }
$systems = Get-SystemRoots $Root
foreach ($s in (Get-SystemList $Root)) { Write-Output ("既存システム：{0} = {1}{2}" -f $s.Name, $s.Path, $(if ($s.Lang) { "（$($s.Lang)）" } else { '' })) }
if ($systems.Count -eq 0) { Write-Output '注意: 既存システムのソースの場所が .harness/config.json にありません。影響調査とコピーは、すでに一覧にあるものだけで進めます。' }
Set-OrchestratorLock $Root

# ---------------------------------------------------------------- エージェントの呼び出し
$config = Get-HarnessConfig $Root
$agentCmd = 'copilot'
$agentArgs = @('-p', '{prompt}', '--agent', '{agent}', '--allow-all', '-s', '--no-ask-user')
$timeoutMinutes = 60
$retryWait = 60
$maxParallel = 0
if ($config.agent) {
    if ($null -ne $config.agent.maxParallel) { $maxParallel = [int]$config.agent.maxParallel }
    if ($null -ne $config.agent.retryWaitSeconds) { $retryWait = [int]$config.agent.retryWaitSeconds }
    if ($config.agent.command) { $agentCmd = [string]$config.agent.command }
    if ($config.agent.args) { $agentArgs = @(); foreach ($a in $config.agent.args) { $agentArgs += [string]$a } }
    if ($config.agent.timeoutMinutes) { $timeoutMinutes = [int]$config.agent.timeoutMinutes }
}
$launcher = $null
$found = @(Get-Command $agentCmd -ErrorAction SilentlyContinue)
$pick = $null
foreach ($c in $found) { if ([System.IO.Path]::GetExtension([string]$c.Path) -eq '.ps1') { $pick = $c; break } }
if (-not $pick -and $found.Count -gt 0) { $pick = $found[0] }
if (-not $pick) { Write-Output "エラー: エージェントを呼び出すコマンド「$agentCmd」が見つかりません。Copilot CLI を入れるか、.harness/config.json の agent.command を確認してください。"; exit 1 }
$exePath = [string]$pick.Path
$ext = [System.IO.Path]::GetExtension($exePath).ToLowerInvariant()
if ($ext -eq '.ps1') { $launcher = @{ Exe = (Get-Process -Id $PID).Path; Pre = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $exePath) } }
elseif ($ext -eq '.cmd' -or $ext -eq '.bat') { $launcher = @{ Exe = $env:ComSpec; Pre = @('/d', '/c', $exePath) } }
else { $launcher = @{ Exe = $exePath; Pre = @() } }
# Copilot CLI が非対話でもリポジトリの agents / skills を読むようにする
$env:GITHUB_COPILOT_PROMPT_MODE_EXTENSIONS = 'true'

function ConvertTo-ArgString {
    param([string[]]$Items)
    $out = @()
    foreach ($a in $Items) {
        if ($a -eq '' -or $a -match '[\s"]') { $out += ('"' + (($a -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"') }
        else { $out += $a }
    }
    return ($out -join ' ')
}

$logDir = Join-Path $Root '.harness/agent-logs'
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$csvRel = "tasks/metrics/$projectId-agents.csv"
$csvPath = Join-Path $Root $csvRel
if (-not (Test-Path -LiteralPath $csvPath)) { Write-Utf8File $csvPath "time,task,agent,step,exitCode,seconds,prompt,model,harness,via`n" }

function New-Job {
    # 工程の決まった依頼から、エージェントの呼び出しを作る
    param([string]$Step, [string]$Task, [string]$WorkDir, [string]$Name, [int]$AheadBefore = 0)
    $sp = Get-StepPrompt -Root $Root -Step $Step -Values @{ project = $projectId; task = $Task }
    return @{ Task = $(if ($Task) { $Task } else { $projectId }); Agent = $sp.Agent; Step = $(if ($Name) { $Name } else { $Step }); Prompt = $sp.Text; Version = $sp.Version; WorkDir = $WorkDir; AheadBefore = $AheadBefore }
}
$script:agentCalls = 0

function Test-JobDone {
    # エージェントが何かをしたか（やり直しの判断に使う）
    param($Job)
    switch ($Job.Agent) {
        'implementer' {
            if (Test-Path -LiteralPath (Join-Path $Job.WorkDir "tasks/escalations/$($Job.Task).md")) { return $true }
            return ((Get-AheadCount $Job.Task) -gt [int]$Job.AheadBefore)
        }
        'reviewer' { return [bool](Get-Verdict $Job.Task) }
        default { return (@(& git -C $Root status --porcelain -- tasks knowledge).Count -gt 0) }
    }
}

function Invoke-Agents {
    # エージェントを同時に起動し、すべて終わるまで待つ。Jobs：@{ Task; Agent; Step; Prompt; WorkDir; AheadBefore }
    # 失敗して何も変わっていないものは、少し待って1回だけやり直す
    param([object[]]$Jobs)
    $results = @(Start-AgentBatch $Jobs)
    $again = @($results | Where-Object { $_.Code -ne 0 -and -not (Test-JobDone $_.Job) } | ForEach-Object { $_.Job })
    if ($again.Count -gt 0) {
        Write-Output ("  失敗したエージェントが {0} 件あります。{1} 秒待って1回だけやり直します" -f $again.Count, $retryWait)
        if ($retryWait -gt 0) { Start-Sleep -Seconds $retryWait }
        foreach ($j in $again) { $j.Step = "$($j.Step)-retry" }
        $null = @(Start-AgentBatch $again)
    }
}

function Start-AgentBatch {
    # 同時実行数の上限（maxParallel）があれば、その数ずつに分けて動かす
    param([object[]]$Jobs)
    if ($maxParallel -gt 0 -and $Jobs.Count -gt $maxParallel) {
        for ($k = 0; $k -lt $Jobs.Count; $k += $maxParallel) {
            $last = [Math]::Min($k + $maxParallel, $Jobs.Count) - 1
            Start-AgentGroup @($Jobs[$k..$last])
        }
        return
    }
    Start-AgentGroup $Jobs
}

function Start-AgentGroup {
    param([object[]]$Jobs)
    $running = @()
    # 依頼の最後の tools/save-step.ps1 は、まとめ役から動いているときは何もしない（記録と commit はまとめ役が行う）
    #   エージェントのプロセスにだけ渡す（このシェルに残さない）
    $env:HARNESS_ORCHESTRATED = '1'
    foreach ($j in $Jobs) {
        $items = @()
        foreach ($a in $agentArgs) { $items += (($a -replace '\{prompt\}', $j.Prompt) -replace '\{agent\}', $j.Agent) }
        $argString = ConvertTo-ArgString (@($launcher.Pre) + $items)
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $base = Join-Path $logDir ("{0}-{1}-{2}-{3}" -f $stamp, $j.Task, $j.Agent, $j.Step)
        $p = Start-Process -FilePath $launcher.Exe -ArgumentList $argString -WorkingDirectory $j.WorkDir -RedirectStandardOutput "$base.out.log" -RedirectStandardError "$base.err.log" -PassThru -NoNewWindow
        $null = $p.Handle   # 終了コードを取れるようにする
        $running += [pscustomobject]@{ Job = $j; Process = $p; Started = Get-Date }
        $script:agentCalls++
        Write-Host ("  起動: {0} {1}（{2}）" -f $j.Agent, $j.Task, $j.Step)
    }
    Remove-Item Env:HARNESS_ORCHESTRATED -ErrorAction SilentlyContinue
    $deadline = (Get-Date).AddMinutes($timeoutMinutes)
    foreach ($r in $running) {
        $left = [int][Math]::Max(1000, ($deadline - (Get-Date)).TotalMilliseconds)
        if (-not $r.Process.WaitForExit($left)) {
            try { $r.Process.Kill() } catch { }
            Write-Host ("  時間切れ: {0} {1}（{2} 分）" -f $r.Job.Agent, $r.Job.Task, $timeoutMinutes)
        }
        $code = $(if ($r.Process.HasExited) { $r.Process.ExitCode } else { -1 })
        $sec = [int]((Get-Date) - $r.Started).TotalSeconds
        $null = Add-StepRecord -Root $Root -ProjectId $projectId -Task $r.Job.Task -Agent $r.Job.Agent -Step $r.Job.Step -ExitCode ([string]$code) -Seconds ([string]$sec) -Prompt $r.Job.Version -Via 'run-project'
        [pscustomobject]@{ Job = $r.Job; Code = $code }
    }
}

function Save-Changes {
    # 指定したパスの変更を commit する（変更がなければ何もしない）
    param([string[]]$Paths, [string]$Message)
    & git -C $Root add -A -- @($Paths) 2>&1 | Out-Null
    & git -C $Root diff --cached --quiet
    if ($LASTEXITCODE -eq 0) { return }
    & git -C $Root commit -q -m $Message 2>&1 | ForEach-Object { Write-Output "  $_" }
    if ($LASTEXITCODE -ne 0) { Write-Output "  注意: commit に失敗しました（$Message）" }
}

function Get-Verdict {
    param([string]$TaskId)
    $review = Get-TaskReview $Root $TaskId
    if (-not $review) { return }
    if ($review.Commit -or $review.Verdict -eq '合格') {
        if (-not $review.Commit -or $review.Commit -ne (Get-TaskCommit $Root $TaskId)) { return }
    }
    return $review.Verdict
}

function Get-AheadCount {
    param([string]$TaskId)
    $n = ((& git -C $Root rev-list --count "$release..task/$TaskId" 2>$null) | Select-Object -First 1)
    if (-not $n) { return 0 }
    return [int]$n
}

$stateFile = Join-Path $Root '.harness/run-state.json'
$state = @{}
if (Test-Path -LiteralPath $stateFile) {
    try { foreach ($p in ((Read-Utf8File $stateFile) | ConvertFrom-Json).PSObject.Properties) { $state[$p.Name] = [int]$p.Value } } catch { }
}
function Save-State { Write-Utf8File $stateFile (([pscustomobject]$state) | ConvertTo-Json) }

$held = @()
function Set-Hold {
    # タスクを保留にし、エスカレーション票を統合ブランチに残す
    param([string]$TaskId, [string]$Reason)
    $dst = Join-Path $Root "tasks/escalations/$TaskId.md"
    $wt = Get-TaskWorktreePath -Root $Root -TaskId $TaskId
    $src = $(if ($wt) { Join-Path $wt "tasks/escalations/$TaskId.md" } else { $null })
    if ($src -and (Test-Path -LiteralPath $src)) { Write-Utf8File $dst ((Read-Utf8File $src) + "`n`n<!-- まとめ役：$Reason -->`n") }
    else { Write-Utf8File $dst ("# エスカレーション票：$TaskId`n`n- 理由：$Reason`n- 作業中の worktree：$wt`n- ログ：.harness/agent-logs/`n") }
    & (Join-Path $PSScriptRoot 'set-task-status.ps1') -Path $Path -Task $TaskId -Status '保留' -Root $Root | Out-Null
    Save-Changes @("tasks/escalations/$TaskId.md") "[TASKS] $TaskId を保留にする（$Reason）"
    $script:held += "$TaskId：$Reason"
    Write-Output "  保留: $TaskId（$Reason）"
}


# ---------------------------------------------------------------- 保留のタスクの再開（-Retry）
foreach ($rid in $Retry) {
    $rt = @((Get-TaskList $Path).Tasks | Where-Object { $_.Id -eq $rid })
    if ($rt.Count -eq 0) { Write-Output "エラー: タスク $rid がありません。"; exit 1 }
    if ($rt[0].Status -ne '保留') { Write-Output "エラー: $rid は保留ではありません（今の状態：$($rt[0].Status)）。"; exit 1 }
    $wt = Get-TaskWorktreePath -Root $Root -TaskId $rid
    if (-not $wt) { Write-Output "エラー: $rid の worktree がありません。"; exit 1 }
    try { Update-TaskWorktreeForDesign -Root $Root -Task $rt[0] -TasksPath $Path -Release $release }
    catch { Write-Output "エラー: $rid を再開できません。$($_.Exception.Message)"; exit 1 }
    $escalation = "tasks/escalations/$rid.md"
    $we = Join-Path $wt $escalation
    if (Test-Path -LiteralPath $we) {
        & git -C $wt ls-files --error-unmatch -- "tasks/escalations/$rid.md" 2>$null | Out-Null
        $tracked = ($LASTEXITCODE -eq 0)
        $savedNote = [System.IO.File]::ReadAllBytes($we)
        Remove-Item -LiteralPath $we -Force
        if ($tracked) {
            $ref = $(if (@($rt[0].DesignIds).Count -gt 0) { @($rt[0].DesignIds)[0] } else { '-' })
            & git -C $wt commit -q -m "[$rid] エスカレーション票を片付ける" -m "Refs: $ref" --only -- $escalation 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) {
                [System.IO.File]::WriteAllBytes($we, $savedNote)
                Write-Output "エラー: $rid のエスカレーション票を片付けられませんでした。"
                exit 1
            }
        }
    }
    foreach ($f in @("tasks/reviews/$rid.md", "tasks/escalations/$rid.md")) {
        $fp = Join-Path $Root $f
        if (Test-Path -LiteralPath $fp) { Remove-Item -LiteralPath $fp -Force }
    }
    $state["$projectId/$rid"] = 0
    Save-State
    & (Join-Path $PSScriptRoot 'set-task-status.ps1') -Path $Path -Task $rid -Status '実装中' -Root $Root | Out-Null
    Save-Changes @('tasks') "[TASKS] $rid を再開する"
    Write-Output "再開: $rid（worktree：$wt）"
}

# チームの地図（汎用ナレッジの team/）から .github/instructions/team.instructions.md を作り直す
$teamOut = @(& (Join-Path $PSScriptRoot 'build-team-instructions.ps1') -Root $Root)
if ($teamOut.Count -gt 0) { Save-Changes @('.github/instructions') '[HARNESS] チームの instructions を更新する' }

# ---------------------------------------------------------------- 0. 設計の変更
Write-Step '設計の承認と変更'
$designFull = Join-Path $Root $designRel
foreach ($l in @(& (Join-Path $PSScriptRoot 'sync-design.ps1') -Path $Path -Root $Root -Mark)) { Write-Output "  $l" }
$dinfo0 = Get-DesignInfo $designFull
# 見直しに進めるのは、人が承認し直した（承認の記録がある）項目だけ
$apMap = @{}; foreach ($s in $dinfo0.Sections) { if ($s.Id) { $apMap[$s.Id] = $(if ($s.Approval -eq '承認済み' -and $s.ApprovedHash) { '承認済み' } else { '未' }) } }
$pendingItems = @($dinfo0.Sections | Where-Object { $_.Id -match '^DD-' -and $_.Approval -ne '承認済み' } | ForEach-Object { "$($_.Id)（$($_.Approval)）" })
Write-Output ("  承認済みの詳細設計：{0} 件{1}" -f $approvedCount, $(if ($pendingItems.Count -gt 0) { "。まだ進めない項目：$($pendingItems -join ', ')" } else { '' }))
$review = @((Get-TaskList $Path).Tasks | Where-Object { $_.Status -eq '要確認' })
$ready = @($review | Where-Object { $t = $_; @($t.DesignIds | Where-Object { $apMap.ContainsKey($_) -and $apMap[$_] -ne '承認済み' }).Count -eq 0 })
if ($ready.Count -gt 0) {
    Write-Output "  要確認のタスクを planner に見直させます：$(@($ready | ForEach-Object { $_.Id }) -join ', ')"
    Invoke-Agents @(New-Job -Step 'design-change' -WorkDir $Root)
    Save-Changes @('tasks', 'knowledge') "[TASKS] $projectId の設計の変更を見直す"
}
$stillReview = @((Get-TaskList $Path).Tasks | Where-Object { $_.Status -eq '要確認' } | ForEach-Object { $_.Id })
# 見直しを終えたタスクは、新しい受け入れ条件でレビューし直すので、差し戻しの回数を数え直す
foreach ($t in $review) { if ($stillReview -notcontains $t.Id) { $state["$projectId/$($t.Id)"] = 0 } }
if ($review.Count -gt 0) { Save-State }
if ($stillReview.Count -gt 0) { Write-Output "  要確認のまま（人が設計項目を承認し直すか、見直す）：$($stillReview -join ', ')" }

# ---------------------------------------------------------------- 1. 影響調査
Write-Step '影響調査'
for ($i = 0; $i -le $MaxPlanAttempts; $i++) {
    $todo = Get-UninvestigatedItems -Root $Root -DesignPath $designFull -FilesPath (Join-Path $Root $filesRel)
    if ($todo.Count -eq 0) { break }
    if ($i -eq $MaxPlanAttempts) { Write-Output "  注意: 次の設計項目の影響調査ができませんでした：$($todo -join ', ')"; break }
    Write-Output "  まだ影響調査をしていない設計項目：$($todo -join ', ')"
    Invoke-Agents @(New-Job -Step 'impact' -WorkDir $Root)
    Save-Changes @('tasks', 'knowledge') "[TASKS] $projectId の影響調査（対象ファイルの一覧）"
}
$rows = @()
if (Test-Path -LiteralPath (Join-Path $Root $filesRel)) { $rows = @((Get-TargetFileList (Join-Path $Root $filesRel)).Rows) }
if ($rows.Count -eq 0) { Write-Output "  注意: 対象ファイルの一覧（$filesRel）が空です。.harness/agent-logs/ を確認してください（このまま進めます）。" }
Write-Output "  対象ファイル：$($rows.Count) 件"

# ---------------------------------------------------------------- 2. コピー
Write-Step '対象ファイルのコピー'
$copyOk = $false
for ($i = 0; $i -le $MaxPlanAttempts; $i++) {
    $copyOut = @(& (Join-Path $PSScriptRoot 'copy-sources.ps1') -Path (Join-Path $Root $filesRel) -Root $Root)
    $copyCode = $LASTEXITCODE
    foreach ($l in $copyOut) { Write-Output "  $l" }
    if ($copyCode -eq 0) { $copyOk = $true; break }
    if ($i -eq $MaxPlanAttempts) { break }
    # 一覧の誤り（他チームの範囲、対象外、未承認の設計項目など）は、影響調査の依頼で planner に直させる（依頼の中で copy-sources を通す）
    Invoke-Agents @(New-Job -Step 'impact' -Name 'impact-fix' -WorkDir $Root)
    Save-Changes @('tasks', 'knowledge') "[TASKS] $projectId の対象ファイルの一覧を直す"
}
if (-not $copyOk) { Write-Output "  注意: コピーできなかったファイルがあります。$filesRel を確かめてください（このまま進めます）。" }

# ---------------------------------------------------------------- 3. 計画
Write-Step '計画（タスク分解）'
$planOk = $false
for ($i = 0; $i -le $MaxPlanAttempts; $i++) {
    $chk = @(& (Join-Path $PSScriptRoot 'check-tasks.ps1') -Path $Path -Root $Root)
    if ($LASTEXITCODE -eq 0) { $planOk = $true; Write-Output "  タスク定義のチェック：OK（$(@((Get-TaskList $Path).Tasks).Count) タスク）"; break }
    if ($i -eq $MaxPlanAttempts) { break }
    Invoke-Agents @(New-Job -Step 'plan' -WorkDir $Root)
    Save-Changes @('tasks', 'knowledge') "[TASKS] $projectId のタスク分解"
    & (Join-Path $PSScriptRoot 'copy-sources.ps1') -Path (Join-Path $Root $filesRel) -Root $Root | ForEach-Object { Write-Output "  $_" }
}
if (-not $planOk) { Write-Output "  注意: タスク定義のチェックに、直りきらない注意があります（$MaxPlanAttempts 回）。$tasksRel を確かめてください（このまま進めます。/harness-start でも確かめられる）。" }
# 計画したときの設計の内容をタスクに記録する（あとで設計項目が変わったら「要確認」にするため）
& (Join-Path $PSScriptRoot 'sync-design.ps1') -Path $Path -Root $Root -Mark | ForEach-Object { Write-Output "  $_" }

# ---------------------------------------------------------------- 4. 結合テスト項目
Write-Step '結合テスト項目'
for ($i = 0; $i -le $MaxPlanAttempts; $i++) {
    $it = $null
    if (Test-Path -LiteralPath (Join-Path $Root $itRel)) { $it = ((& (Join-Path $PSScriptRoot 'check-it.ps1') -Path (Join-Path $Root $itRel) -Root $Root -AsJson) | Out-String) | ConvertFrom-Json }
    if ($it -and $it.ok -and $it.status -eq '作成済み') { Write-Output "  結合テスト項目：作成済み（$($it.summary.items) 項目）"; break }
    if ($it -and $it.summary.questions -gt 0) { Write-Output "  注意: 結合テスト項目に要確認が $($it.summary.questions) 件あります。人が答える必要があるので、/harness-step-test-items で答えてください（実装は続けます）"; break }
    if ($i -eq $MaxPlanAttempts) { Write-Output '  注意: 結合テスト項目が作成済みになりませんでした（実装は続けます。完了確認で未完了になります）'; break }
    Invoke-Agents @(New-Job -Step 'it' -WorkDir $Root)
    Save-Changes @('tasks') "[TASKS] $projectId の結合テスト項目"
}

# ---------------------------------------------------------------- 5. 実装・レビュー・統合
for ($round = 1; $round -le 100; $round++) {
    $beforeStatuses = (@((Get-TaskList $Path).Tasks | ForEach-Object { "$($_.Id)=$($_.Status)" }) -join ',')
    Write-Step "実装（ウェーブ $round）"
    & (Join-Path $PSScriptRoot 'schedule-tasks.ps1') -Path $Path -Root $Root -CreateWorktrees | ForEach-Object { Write-Output "  $_" }

    for ($cycle = 1; $cycle -le ($MaxFixes + 2); $cycle++) {
        $toImpl = @(); $toFix = @(); $toReview = @()
        foreach ($t in @((Get-TaskList $Path).Tasks | Where-Object { $_.Status -eq '実装中' })) {
            $v = Get-Verdict $t.Id
            $ahead = Get-AheadCount $t.Id
            $key = "$projectId/$($t.Id)"
            if ($v -eq '合格') { continue }
            if ($ahead -eq 0) { $toImpl += $t; continue }
            if ($v -eq '人に確認') { Set-Hold $t.Id 'レビューの判定が「人に確認」'; continue }
            if ($v -eq '差し戻し') {
                $n = $(if ($state.ContainsKey($key)) { $state[$key] } else { 0 })
                if ($n -ge $MaxFixes) { Set-Hold $t.Id "差し戻しを $MaxFixes 回直しても合格しない"; continue }
                $toFix += $t; continue
            }
            $toReview += $t
        }
        if (($toImpl.Count + $toFix.Count + $toReview.Count) -eq 0) { break }

        # 実装・修正（同時に動かす）
        $jobs = @(); $aheadBefore = @{}
        foreach ($t in $toImpl) {
            $wt = Get-TaskWorktreePath -Root $Root -TaskId $t.Id
            if (-not $wt) { Set-Hold $t.Id 'worktree が見つからない'; continue }
            $aheadBefore[$t.Id] = 0
            $jobs += New-Job -Step 'implement' -Task $t.Id -WorkDir $wt
        }
        foreach ($t in $toFix) {
            $wt = Get-TaskWorktreePath -Root $Root -TaskId $t.Id
            if (-not $wt) { Set-Hold $t.Id 'worktree が見つからない'; continue }
            $key = "$projectId/$($t.Id)"
            $state[$key] = $(if ($state.ContainsKey($key)) { $state[$key] } else { 0 }) + 1
            $aheadBefore[$t.Id] = Get-AheadCount $t.Id
            $jobs += New-Job -Step 'implement' -Task $t.Id -WorkDir $wt -Name "fix$($state[$key])" -AheadBefore $aheadBefore[$t.Id]
        }
        Save-State
        if ($jobs.Count -gt 0) {
            Invoke-Agents $jobs
            foreach ($j in $jobs) {
                $wt = $j.WorkDir
                if (Test-Path -LiteralPath (Join-Path $wt "tasks/escalations/$($j.Task).md")) { Set-Hold $j.Task 'implementer がエスカレーション票を書いた'; continue }
                if ((Get-AheadCount $j.Task) -le $aheadBefore[$j.Task]) { Set-Hold $j.Task 'implementer が commit しなかった'; continue }
                $rf = Join-Path $Root "tasks/reviews/$($j.Task).md"
                if (Test-Path -LiteralPath $rf) { Remove-Item -LiteralPath $rf -Force }   # 直したので、もう一度レビューする
                $toReview += @((Get-TaskList $Path).Tasks | Where-Object { $_.Id -eq $j.Task })
            }
            Save-Changes @('tasks/reviews') "[TASKS] 差し戻しの修正を受けて、レビューをやり直す"
        }

        # レビュー（同時に動かす）
        $rjobs = @()
        foreach ($t in $toReview) {
            if ((Get-TaskList $Path).Tasks | Where-Object { $_.Id -eq $t.Id -and $_.Status -ne '実装中' }) { continue }
            $rjobs += New-Job -Step 'review' -Task $t.Id -WorkDir $Root
        }
        if ($rjobs.Count -gt 0) {
            Invoke-Agents $rjobs
            foreach ($j in $rjobs) {
                $v = Get-Verdict $j.Task
                if (-not $v) { Set-Hold $j.Task 'reviewer がレビュー結果を書かなかった'; continue }
                Write-Output "  レビュー: $($j.Task) → $v"
            }
            Save-Changes @('tasks/reviews') "[TASKS] レビュー結果を記録する"
        }
    }

    Write-Step '統合'
    Save-Changes @($csvRel) "[TASKS] $projectId のエージェント呼び出しを記録する"
    $intOut = @(& (Join-Path $PSScriptRoot 'integrate-tasks.ps1') -Path $Path -Root $Root)
    foreach ($l in $intOut) { Write-Output "  $l" }
    # 人が扱う必要のある統合エラーは、そのタスクだけを保留にする。
    foreach ($l in $intOut) {
        $issue = [regex]::Match([string]$l, '^(競合|範囲外): (T-\d+)')
        if (-not $issue.Success) { continue }
        $id = $issue.Groups[2].Value
        if ($issue.Groups[1].Value -eq '競合') {
            Set-Hold $id "統合ブランチに merge すると競合する。task/$id に $release を取り込んで直し、/harness-run で「$id を続きから」と頼んで再開する"
        } else {
            Set-Hold $id "$l。タスクの範囲を見直すか差分を修正し、/harness-run で「$id を続きから」と頼んで再開する"
        }
    }
    $afterStatuses = (@((Get-TaskList $Path).Tasks | ForEach-Object { "$($_.Id)=$($_.Status)" }) -join ',')
    $left = @((Get-TaskList $Path).Tasks | Where-Object { $_.Status -eq '未着手' -or $_.Status -eq '実装中' })
    if ($left.Count -eq 0 -or $afterStatuses -eq $beforeStatuses) { break }
}

# ---------------------------------------------------------------- 6. 結果
Save-Changes @($csvRel) "[TASKS] $projectId のエージェント呼び出しを記録する"
Write-Step '結果'
$final = (Get-TaskList $Path).Tasks
$cnt = [ordered]@{ '未着手' = 0; '実装中' = 0; '保留' = 0; '要確認' = 0; '完了' = 0 }
foreach ($t in $final) { if ($cnt.Contains($t.Status)) { $cnt[$t.Status]++ } }
Write-Output ("  タスク：完了 {0} / 保留 {1} / 要確認 {2} / 実装中 {3} / 未着手 {4}" -f $cnt['完了'], $cnt['保留'], $cnt['要確認'], $cnt['実装中'], $cnt['未着手'])
Write-Output "  エージェントの呼び出し：今回 $($script:agentCalls) 回（記録：$csvRel）"
& (Join-Path $PSScriptRoot 'check-complete.ps1') -Path $Path -Root $Root | ForEach-Object { Write-Output "  $_" }
$complete = ($LASTEXITCODE -eq 0)
Write-Output ''
if ($complete) {
    Write-Output "次にすること（人）：結果を確認し、/harness-complete で完了確認をして main に merge する"
} else {
    Write-Output '次にすること（人）：'
    $holds = @($final | Where-Object { $_.Status -eq '保留' } | ForEach-Object { $_.Id })
    $revs = @($final | Where-Object { $_.Status -eq '要確認' } | ForEach-Object { $_.Id })
    if ($revs.Count -gt 0) { Write-Output "  - 要確認のタスク（$($revs -join ', ')）：設計項目が変わっている。人が /harness-approve で承認し直してから、もう一度 /harness-run を使う（planner が見直す）" }
    $pend = @((Get-DesignInfo $designFull).Sections | Where-Object { $_.Id -and $_.Approval -ne '承認済み' } | ForEach-Object { $_.Id })
    if ($pend.Count -gt 0) { Write-Output "  - 未承認の設計項目（$($pend -join ', ')）：/harness-approve で承認したら、もう一度 /harness-run を使う（その項目から続きを進める）" }
    if ($holds.Count -gt 0) { Write-Output "  - 保留のタスク（$($holds -join ', ')）のエスカレーション票 tasks/escalations/ を読み、分け直すか引き取る。直したら、もう一度 /harness-run を使う（そのタスクから続ける）" }
    Write-Output '  - 上の完了確認で × の項目を確認する'
}
Set-OrchestratorLock $Root -Clear
if ($complete) { exit 0 }
exit 2
