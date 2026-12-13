<#
.SYNOPSIS
  ハーネスのスクリプトとフックの動作確認。一時フォルダにサンプルのリポジトリを作って確かめる。

.DESCRIPTION
  Windows PowerShell 5.1 と PowerShell 7 の両方で実行できる。追加のモジュールは使わない。
  失敗したテストがあれば終了コード 1。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tests/run-tests.ps1
#>
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$repo = Split-Path -Parent $here
Import-Module (Join-Path $repo 'tools/lib/Harness.psm1') -Force

$script:passed = 0
$script:failed = 0
function Assert {
    param([bool]$Condition, [string]$Name, [string]$Detail = '')
    if ($Condition) { $script:passed++; Write-Output "  OK  $Name" }
    else { $script:failed++; Write-Output "  NG  $Name"; if ($Detail) { Write-Output "      $Detail" } }
}
function Get-Ps {
    # 子プロセスで使う PowerShell（今動いているもの）
    return (Get-Process -Id $PID).Path
}
function Invoke-Script {
    # スクリプトを別プロセスで実行し、出力と終了コードを返す
    param([string]$Script, [string[]]$Arguments = @(), [string]$StdIn = $null, [string]$WorkDir)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Get-Ps
    $quoted = @($Arguments | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } })
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $Script + '" ' + ($quoted -join ' ')
    $psi.WorkingDirectory = $WorkDir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    if ($StdIn) {
        $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($StdIn)
        $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    }
    $p.StandardInput.Close()
    $out = $p.StandardOutput.ReadToEnd()
    $err = $p.StandardError.ReadToEnd()
    $p.WaitForExit()
    return [pscustomobject]@{ Out = $out; Err = $err; Code = $p.ExitCode }
}
function Invoke-Git { param([string]$Dir) $a = $args; & git -C $Dir @a 2>&1 | Out-Null }

# ---------------------------------------------------------------- サンプルのリポジトリを作る
# 子プロセス（汎用ナレッジのリポジトリなど）でも commit できるように、作者を環境変数で渡す
$env:GIT_AUTHOR_NAME = 'test'; $env:GIT_AUTHOR_EMAIL = 'test@example.com'
$env:GIT_COMMITTER_NAME = 'test'; $env:GIT_COMMITTER_EMAIL = 'test@example.com'
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('harness-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$work = Join-Path $tmp 'repo'
New-Item -ItemType Directory -Path $work -Force | Out-Null
foreach ($d in @('tools', 'lint', '.githooks')) { Copy-Item -Recurse -Path (Join-Path $repo $d) -Destination (Join-Path $work $d) }
# 案件のリポジトリと同じく .gitattributes を入れる（Windows の Git が 01_変更前・02_変更後 の改行を変えないように）
Copy-Item (Join-Path $repo '.gitattributes') (Join-Path $work '.gitattributes')
New-Item -ItemType Directory -Path (Join-Path $work 'knowledge') -Force | Out-Null
Copy-Item (Join-Path $repo 'knowledge/categories.md') (Join-Path $work 'knowledge/')
Copy-Item (Join-Path $repo 'knowledge/rejected.md') (Join-Path $work 'knowledge/')
foreach ($d in @('docs', 'tasks', '01_変更前', '02_変更後')) { Copy-Item -Recurse -Path (Join-Path $repo "samples/$d") -Destination (Join-Path $work $d) }
foreach ($d in @('findings', 'projects', 'inbox')) { Copy-Item -Recurse -Path (Join-Path $repo "samples/knowledge/$d") -Destination (Join-Path $work "knowledge/$d") }
Set-Content -LiteralPath (Join-Path $work 'lint/exclude.txt') -Value '# なし'
Write-Utf8File (Join-Path $work '.gitignore') ".harness/`n"
Invoke-Git $work init -q -b main
Invoke-Git $work config user.email test@example.com
Invoke-Git $work config user.name test
Invoke-Git $work add -A
Invoke-Git $work commit -q -m '[HARNESS] init' --no-verify
$tools = Join-Path $work 'tools'

try {
    # ------------------------------------------------------------ gitattributes
    Write-Output 'gitattributes'
    $attr = @(& git -C $work check-attr text -- '01_変更前/EC/src/app/main.cpp' '02_変更後/EC/src/app/main.cpp')
    Assert ($attr.Count -eq 2 -and @($attr | Where-Object { $_ -match ': text: unset$' }).Count -eq 2) '01_変更前・02_変更後 は Git に改行を変えさせない（Windows の core.autocrlf でも元の改行を保つ）' ($attr -join "`n")

    # ------------------------------------------------------------ check-tasks
    Write-Output 'check-tasks'
    $r = Invoke-Script (Join-Path $tools 'check-tasks.ps1') @('-Path', 'tasks/P-SAMPLE.md') -WorkDir $work
    Assert ($r.Code -eq 0) 'サンプルのタスクは合格' $r.Out
    Copy-Item (Join-Path $here 'fixtures/tasks-ng.md') (Join-Path $work 'tasks/P-NG.md')
    $r = Invoke-Script (Join-Path $tools 'check-tasks.ps1') @('-Path', 'tasks/P-NG.md') -WorkDir $work
    Assert ($r.Code -eq 1) 'エラーのあるタスクは不合格'
    Assert ($r.Out -match '修正するファイルがありません') '修正するファイルが空を検出' $r.Out
    Assert ($r.Out -match '参照した過去指摘が空') '過去指摘が空を検出'
    Assert ($r.Out -match 'DD-999') '存在しない設計項目を検出'
    Assert ($r.Out -match 'F-9999') '存在しない指摘を検出'
    Assert ($r.Out -match '循環') '依存の循環を検出'
    Assert ($r.Out -match '理由が書かれていません') '理由のない該当なしを検出'
    Assert ($r.Out -match '状態「途中」') '決められた値以外の状態を検出'
    Remove-Item (Join-Path $work 'tasks/P-NG.md')
    $cov = Join-Path $work 'tasks/P-COV.md'
    Write-Utf8File $cov ((Read-Utf8File (Join-Path $work 'tasks/P-SAMPLE.md')) -replace '- 設計項目: DD-004', '- 設計項目: DD-003')
    $r = Invoke-Script (Join-Path $tools 'check-tasks.ps1') @('-Path', 'tasks/P-COV.md') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match '設計項目 DD-004 に対応するタスクがありません') 'タスクのない詳細設計はエラー（計画の承認の代わり）' $r.Out
    Write-Utf8File $cov ((Read-Utf8File $cov) -replace '(?m)^## 対応するタスクがない設計項目\s*\nなし', "## 対応するタスクがない設計項目`n- DD-004：別の案件で対応するため")
    $r = Invoke-Script (Join-Path $tools 'check-tasks.ps1') @('-Path', 'tasks/P-COV.md') -WorkDir $work
    Assert ($r.Code -eq 0) '対象外の理由を書けば通る' $r.Out
    Remove-Item $cov

    # ------------------------------------------------------------ 設計書と設計の承認
    Write-Output 'check-design'
    $r = Invoke-Script (Join-Path $tools 'check-design.ps1') @('-Path', 'docs/design/sample-design.html') -WorkDir $work
    Assert ($r.Code -eq 0) 'サンプルの設計書は合格' $r.Out
    Copy-Item (Join-Path $here 'fixtures/design-ng.html') (Join-Path $work 'docs/design/ng.html')
    $r = Invoke-Script (Join-Path $tools 'check-design.ps1') @('-Path', 'docs/design/ng.html') -WorkDir $work
    Assert ($r.Code -eq 1) 'エラーのある設計書は不合格'
    Assert ($r.Out -match 'meta name="status"') 'status がないことを検出' $r.Out
    Assert ($r.Out -match 'DD-1」は BD-001') 'IDの形を検出'
    Assert ($r.Out -match 'DD-101 に data-from') 'data-from がないことを検出'
    Assert ($r.Out -match 'BD-999') '参照先がないことを検出'
    Assert ($r.Out -match 'DD-103 の見出し') '見出しの形を検出'
    Assert ($r.Out -match 'DD-001 は sample-design.html でも') '同じ案件の設計書との重複を検出'
    Remove-Item (Join-Path $work 'docs/design/ng.html')
    $sd = Join-Path $work 'docs/design/sample-design.html'
    Write-Utf8File $sd ((Read-Utf8File $sd) -replace 'content="承認済み"', 'content="作成中"')
    $r = Invoke-Script (Join-Path $tools 'check-tasks.ps1') @('-Path', 'tasks/P-SAMPLE.md') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match 'まだ承認されていません') '設計書が未承認なら、タスクはエラーになる（設計の承認の強制）' $r.Out
    Invoke-Git $work checkout -- docs/design/sample-design.html

    # ------------------------------------------------------------ 結合テスト項目
    Write-Output 'check-it'
    $itf = Join-Path $work 'tasks/P-SAMPLE-it.md'
    $r = Invoke-Script (Join-Path $tools 'check-it.ps1') @('-Path', 'tasks/P-SAMPLE-it.md') -WorkDir $work
    Assert ($r.Code -eq 0) 'サンプルの結合テスト項目は合格' $r.Out
    $itOrig = Read-Utf8File $itf
    $noIt4 = $itOrig -replace '\| IT-004 \| DD-004 [^\n]*\n', ''
    Write-Utf8File $itf $noIt4
    $r = Invoke-Script (Join-Path $tools 'check-it.ps1') @('-Path', 'tasks/P-SAMPLE-it.md') -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match '警告: 設計項目 DD-004') '作成中なら、対応する項目がない設計項目は警告' $r.Out
    Write-Utf8File $itf ($noIt4 -replace 'status: 作成中', 'status: 作成済み')
    $r = Invoke-Script (Join-Path $tools 'check-it.ps1') @('-Path', 'tasks/P-SAMPLE-it.md') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match 'エラー: 設計項目 DD-004') '作成済みなら、対応する項目がない設計項目はエラー' $r.Out
    $r = Invoke-Script (Join-Path $tools 'check-it.ps1') @('-Path', 'tasks/P-SAMPLE-it.md', '-AsJson') -WorkDir $work
    $j = $r.Out | ConvertFrom-Json
    Assert ((@($j.warnings) -join ' ') -notmatch '観点|要確認' -and $j.summary.byViewpoint.'非影響' -eq 1 -and $j.summary.humanAdded -eq 0) 'サンプルの結合テスト項目は、観点と要確認の警告が出ず、観点ごとの数を出す' $r.Out
    Write-Utf8File $itf ($itOrig -replace '(\| IT-005 [^\n]*)\|  \|  \|', '$1|  | 人が追加 |')
    $r = Invoke-Script (Join-Path $tools 'check-it.ps1') @('-Path', 'tasks/P-SAMPLE-it.md') -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match '人が追加：1' -and $r.Out -match '非影響 1') '人が追加した項目の数と、観点ごとの数を表示する' $r.Out
    Write-Utf8File $itf (($itOrig -replace '\| 非影響 \|', '| 変化 |') -replace '\| IT-002 \| DD-002 \| 条件 \|', '| IT-002 | DD-002 | 例外 |')
    $r = Invoke-Script (Join-Path $tools 'check-it.ps1') @('-Path', 'tasks/P-SAMPLE-it.md') -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match '警告: 観点が「非影響」の項目がありません' -and $r.Out -match '観点「例外」') '非影響の項目がない、決まっていない観点は警告（止めない）' $r.Out
    $q = $itOrig -replace '(## 要確認[^\n]*\n)なし', ('$1' + "- 設定サーバーが応答の途中で切れたときの動作が設計書にない")
    Write-Utf8File $itf $q
    $r = Invoke-Script (Join-Path $tools 'check-it.ps1') @('-Path', 'tasks/P-SAMPLE-it.md', '-AsJson') -WorkDir $work
    $j = $r.Out | ConvertFrom-Json
    Assert ($j.ok -and $j.summary.questions -eq 1 -and ($j.warnings -join ' ') -match '要確認が 1 件') '作成中なら、要確認の残りは警告' $r.Out
    Write-Utf8File $itf ($q -replace 'status: 作成中', 'status: 作成済み')
    $r = Invoke-Script (Join-Path $tools 'check-it.ps1') @('-Path', 'tasks/P-SAMPLE-it.md') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match 'エラー: 要確認が 1 件') '作成済みなのに要確認が残っていればエラー' $r.Out
    Write-Utf8File $itf ($itOrig -replace 'status: 作成中', 'status: 実施済み')
    $r = Invoke-Script (Join-Path $tools 'check-it.ps1') @('-Path', 'tasks/P-SAMPLE-it.md') -WorkDir $work
    Assert ($r.Code -eq 1) '作成中・作成済み以外の status はエラー（実施はハーネスの範囲外）' $r.Out
    Write-Utf8File $itf $itOrig

    # ------------------------------------------------------------ schedule-tasks
    Write-Output 'schedule-tasks'
    $r = Invoke-Script (Join-Path $tools 'schedule-tasks.ps1') @('-Path', 'tasks/P-SAMPLE.md', '-AsJson') -WorkDir $work
    Assert ($r.Code -eq 0) '実行順を決められる' ($r.Out + $r.Err)
    # 5.1 の ConvertFrom-Json は配列を1つのオブジェクトとして返すので、foreach で展開する
    $waves = @(); foreach ($w in ($r.Out | ConvertFrom-Json)) { $waves += $w }
    Assert ($waves.Count -eq 2) 'ウェーブは2つ' $r.Out
    Assert ((@($waves[0].Tasks) -join ',') -eq 'T-001,T-003') 'ウェーブ1は T-001 と T-003（同時実行）'
    Assert ((@($waves[1].Tasks) -join ',') -eq 'T-002,T-004') 'ウェーブ2は T-002（ファイルが重なる）と T-004（依存）'
    Write-Utf8File (Join-Path $work 'tasks/P-DRAFT.md') ((Read-Utf8File (Join-Path $work 'tasks/P-SAMPLE.md')) -replace '- 設計項目: DD-004', '- 設計項目: DD-999')
    $r = Invoke-Script (Join-Path $tools 'schedule-tasks.ps1') @('-Path', 'tasks/P-DRAFT.md', '-CreateWorktrees') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match 'DD-999' -and -not (Test-Path (Join-Path $tmp 'repo-worktrees'))) 'タスク定義のチェックが通らなければ worktree を作らない' $r.Out
    Remove-Item (Join-Path $work 'tasks/P-DRAFT.md')
    $r = Invoke-Script (Join-Path $tools 'schedule-tasks.ps1') @('-Path', 'tasks/P-SAMPLE.md', '-CreateWorktrees') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match 'release/P-SAMPLE') '統合ブランチ以外では worktree を作らない' $r.Out
    Invoke-Git $work switch -q -c release/P-SAMPLE
    $wt = Join-Path $tmp 'repo-worktrees'
    # 一時的な障害と、状態を記録する前に中断された既存 worktree の両方を扱える。
    Invoke-Git $work worktree add -q -b task/T-003 (Join-Path $wt 'T-003')
    $occupied = Join-Path $wt 'T-001'
    Write-Utf8File (Join-Path $occupied 'keep.txt') '作業中のファイル'
    $r = Invoke-Script (Join-Path $tools 'schedule-tasks.ps1') @('-Path', 'tasks/P-SAMPLE.md', '-CreateWorktrees') -WorkDir $work
    $partial = (Get-TaskList (Join-Path $work 'tasks/P-SAMPLE.md')).Tasks
    Assert ($r.Code -eq 1 -and $partial[0].Status -eq '未着手' -and $partial[2].Status -eq '実装中' -and (Test-Path (Join-Path $occupied 'keep.txt'))) '作成できる worktree は準備し、使用中の場所は保持する' ($r.Out + $r.Err)
    Remove-Item -LiteralPath $occupied -Recurse
    $r = Invoke-Script (Join-Path $tools 'schedule-tasks.ps1') @('-Path', 'tasks/P-SAMPLE.md', '-CreateWorktrees') -WorkDir $work
    Assert ($r.Code -eq 0) 'worktree を作れる' ($r.Out + $r.Err)
    Assert (Test-Path (Join-Path $wt 'T-001/.harness/current-task.json')) 'T-001 の worktree に current-task.json がある'
    Assert (Test-Path (Join-Path $wt 'T-003/02_変更後/EC/src/config/loader.cpp')) 'T-003 の worktree にソースがある'
    $st = @{}; foreach ($t in (Get-TaskList (Join-Path $work 'tasks/P-SAMPLE.md')).Tasks) { $st[$t.Id] = $t.Status }
    Assert ($st['T-001'] -eq '実装中' -and $st['T-003'] -eq '実装中' -and $st['T-002'] -eq '未着手') '作ったタスクの状態が実装中になる'
    Assert (@(& git -C $work status --porcelain -- tasks/P-SAMPLE.md).Count -eq 0) '状態の変更が commit されている'
    $r = Invoke-Script (Join-Path $tools 'schedule-tasks.ps1') @('-Path', 'tasks/P-SAMPLE.md') -WorkDir $work
    Assert ($r.Out -match '待ち.*T-002' -and $r.Out -match 'T-004') '実装中のタスクとファイルが重なるもの・依存するものは待ちになる' $r.Out
    # commit していない変更と、手で消した worktree
    Remove-Item -Recurse -Force (Join-Path $wt 'T-001')
    $t = (Read-Utf8File (Join-Path $work 'tasks/P-SAMPLE.md')) -replace '(?s)(## T-001.*?- 状態: )実装中', '$1未着手'
    Write-Utf8File (Join-Path $work 'tasks/P-SAMPLE.md') $t
    Write-Utf8File (Join-Path $work '02_変更後/EC/docs/memo.txt') "memo`n"
    $r = Invoke-Script (Join-Path $tools 'schedule-tasks.ps1') @('-Path', 'tasks/P-SAMPLE.md', '-CreateWorktrees') -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match 'commit していなかった変更' -and @(& git -C $work status --porcelain -- 02_変更後).Count -eq 0 -and (Test-Path (Join-Path $wt 'T-001/.harness/current-task.json'))) 'commit していない変更は先に commit し、手で消した worktree の跡があっても作り直せる' ($r.Out + $r.Err)
    # git init しただけのリポジトリ（ローカルだけで管理）でも、main とハーネスの commit を作ってから始める
    $bare = Join-Path $tmp 'fresh'
    New-Item -ItemType Directory -Path $bare -Force | Out-Null
    Invoke-Git $bare init -q
    $r = Invoke-Script (Join-Path (Split-Path -Parent $here) 'tools/install-harness.ps1') @('-Target', $bare) -WorkDir (Split-Path -Parent $here)
    $r = Invoke-Script (Join-Path $bare 'tools/new-project.ps1') @('-Id', 'P-FRESH', '-Name', 'x') -WorkDir $bare
    $mainOk = $false; & git -C $bare show-ref --verify --quiet refs/heads/main; if ($LASTEXITCODE -eq 0) { $mainOk = $true }
    $tracked = @(& git -C $bare ls-files -- tools/lib/Harness.psm1 .github/skills/harness-run/SKILL.md)
    Assert ($r.Code -eq 0 -and $mainOk -and $tracked.Count -eq 2 -and $r.Out -match '最初の commit') 'commit のないリポジトリでも、main にハーネスを commit してから統合ブランチを作る' ($r.Out + $r.Err)
    Assert ((Get-MainBranch $bare) -eq 'main') 'merge 先は main'

    # ------------------------------------------------------------ lint-findings
    Write-Output 'lint-findings'
    $r = Invoke-Script (Join-Path $tools 'lint-findings.ps1') @('-Path', 'knowledge/projects/P-SAMPLE.md') -WorkDir $work
    Assert ($r.Code -eq 0) 'サンプルの案件MDは合格' $r.Out
    Copy-Item (Join-Path $here 'fixtures/project-ng.md') (Join-Path $work 'knowledge/projects/P-NG.md')
    $r = Invoke-Script (Join-Path $tools 'lint-findings.ps1') @('-Path', 'knowledge/projects/P-NG.md') -WorkDir $work
    Assert ($r.Code -eq 1) 'エラーのある案件MDは不合格'
    Assert ($r.Out -match 'カテゴリ「なんでも」') 'カテゴリ外を検出' $r.Out
    Assert ($r.Out -match '混入工程「製造」') '工程の値を検出'
    Assert ($r.Out -match '重大度') '重大度の値を検出'
    Assert ($r.Out -match '原因が「確認不足」だけ') 'あいまいな原因を検出'
    Assert ($r.Out -match '警告: .*チェック観点') 'チェック観点の形を警告'
    Remove-Item (Join-Path $work 'knowledge/projects/P-NG.md')

    # ------------------------------------------------------------ apply-knowledge と汎用ナレッジ
    Write-Output 'apply-knowledge / shared knowledge'
    Copy-Item (Join-Path $here 'fixtures/proposal-blank.md') (Join-Path $work 'knowledge/inbox/KP-0002.md')
    $r = Invoke-Script (Join-Path $tools 'apply-knowledge.ps1') @('-Path', 'knowledge/inbox/KP-0002.md') -WorkDir $work
    Assert ($r.Code -eq 1) '止まる（判定が空、または汎用ナレッジが未設定）'
    Remove-Item (Join-Path $work 'knowledge/inbox/KP-0002.md')
    Write-Utf8File (Join-Path $work 'knowledge/inbox/KP-0003.md') ((Read-Utf8File (Join-Path $work 'knowledge/inbox/KP-0001.md')) -replace 'KP-0001', 'KP-0003')
    $r = Invoke-Script (Join-Path $tools 'apply-knowledge.ps1') @('-Path', 'knowledge/inbox/KP-0003.md', '-Date', '2026-12-06') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match '汎用ナレッジが設定されていません') '汎用ナレッジが未設定なら、何もせずに止まる' $r.Out
    Assert ((Read-Frontmatter (Read-Utf8File (Join-Path $work 'knowledge/inbox/KP-0003.md'))).Meta['status'] -ne '判断済み') '止まったときは何も変更しない'
    $shared = Join-Path $tmp 'shared-knowledge'
    $r = Invoke-Script (Join-Path $tools 'init-shared-knowledge.ps1') @('-Path', $shared) -WorkDir $work
    Assert ($r.Code -eq 0 -and (Test-Path (Join-Path $shared '.git')) -and (Test-Path (Join-Path $shared 'findings')) -and (Test-Path (Join-Path $shared 'rejected.md'))) '汎用ナレッジのリポジトリを作れる' ($r.Out + $r.Err)
    Assert ((Read-Utf8File (Join-Path $work '.harness/config.json')) -match 'sharedKnowledge') '設定ファイルにパスが書かれる'
    Remove-Item -Recurse -Force (Join-Path $shared 'team'), (Join-Path $shared 'impact')
    Invoke-Git $shared add -A
    Invoke-Git $shared commit -q -m '古い版の汎用ナレッジ'
    $r = Invoke-Script (Join-Path $tools 'init-shared-knowledge.ps1') @('-Path', $shared) -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match '足りないフォルダ' -and (Test-Path (Join-Path $shared 'team')) -and (Test-Path (Join-Path $shared 'impact'))) '古い版の汎用ナレッジには、足りないフォルダを足す' ($r.Out + $r.Err)
    $r = Invoke-Script (Join-Path $tools 'init-shared-knowledge.ps1') @('-Path', (Join-Path $work 'inside')) -WorkDir $work
    Assert ($r.Code -eq 1) '案件のリポジトリの中には作らない' $r.Out
    $r = Invoke-Script (Join-Path $tools 'apply-knowledge.ps1') @('-Path', 'knowledge/inbox/KP-0003.md', '-Date', '2026-12-06') -WorkDir $work
    Assert ($r.Code -eq 0) '判定済みの提案を反映できる' ($r.Out + $r.Err)
    $g1 = Join-Path $shared 'findings/G-0001.md'
    Assert ((Test-Path $g1) -and -not (Test-Path (Join-Path $work 'knowledge/findings/F-0002.md'))) '承認した候補は、共有の欄によらず汎用ナレッジに G-0001 として登録される'
    if (Test-Path $g1) {
        $fm = Read-Frontmatter (Read-Utf8File $g1)
        Assert ($fm.Meta['category'] -eq 'リソース・メモリ管理') '修正承認したカテゴリで登録される'
        Assert ($fm.Meta['proposal'] -eq 'KP-0003') '元の提案IDが残る'
    }
    Assert ((Read-Utf8File (Join-Path $work 'knowledge/findings/F-0001.md')) -match '## 発生事例[\s\S]*KP-0003') '統合した候補が既存の指摘（F-0001）の発生事例に追記される'
    Assert ((Read-Utf8File (Join-Path $shared 'rejected.md')) -match 'KP-0003 \| 候補3') '却下した候補が汎用ナレッジの rejected.md に記録される'
    Assert ((Read-Frontmatter (Read-Utf8File (Join-Path $work 'knowledge/inbox/KP-0003.md'))).Meta['status'] -eq '判断済み') '提案が判断済みになる'
    Assert ($r.Out -match '昇格の提案') '昇格の提案を表示する'
    $r = Invoke-Script (Join-Path $tools 'apply-knowledge.ps1') @('-Path', 'knowledge/inbox/KP-0003.md') -WorkDir $work
    Assert ($r.Code -eq 1) '反映済みの提案は二重に反映しない'
    Invoke-Git $work add -A
    Invoke-Git $work commit -q -m '[KNOWLEDGE] KP-0003' -m 'Knowledge-Apply: KP-0003'
    Invoke-Git $shared add -A
    Invoke-Git $shared commit -q -m '[KNOWLEDGE] KP-0003'
    $r = Invoke-Script (Join-Path $tools 'apply-knowledge.ps1') @('-Path', 'knowledge/inbox/KP-0001.md', '-Date', '2026-12-06', '-Commit') -WorkDir $work
    Assert ($r.Code -eq 0 -and (Test-Path (Join-Path $shared 'findings/G-0002.md'))) '続けて反映すると G-0002 になる' ($r.Out + $r.Err)
    Assert ((@(& git -C $shared log --format=%B) -join "`n") -match 'Knowledge-Apply: KP-0001') '汎用ナレッジのリポジトリにも commit される'
    Assert ((@(& git -C $work log -1 --format=%B) -join "`n") -match 'Knowledge-Apply: KP-0001') '案件のリポジトリに Knowledge-Apply 付きで commit される'
    $r = Invoke-Script (Join-Path $tools 'search-knowledge.ps1') @('-Module', '設定管理') -WorkDir $work
    Assert ($r.Out -match 'F-0001' -and $r.Out -match 'G-0001（汎用）') '検索で案件と汎用の両方が見つかる' $r.Out
    $r = Invoke-Script (Join-Path $tools 'search-knowledge.ps1') @('-Category', '性能') -WorkDir $work
    Assert ($r.Out -match '該当なし') '該当がなければ「該当なし」' $r.Out
    Write-Utf8File (Join-Path $work 'tasks/P-G.md') ((Read-Utf8File (Join-Path $work 'tasks/P-SAMPLE.md')) -replace '参照した過去指摘: F-0001', '参照した過去指摘: G-0001')
    $r = Invoke-Script (Join-Path $tools 'check-tasks.ps1') @('-Path', 'tasks/P-G.md') -WorkDir $work
    Assert ($r.Code -eq 0) 'タスクから汎用の指摘（G-）を参照できる' $r.Out
    Remove-Item (Join-Path $work 'tasks/P-G.md')
    New-Item -ItemType Directory -Path (Join-Path $shared 'lint/rules'), (Join-Path $shared 'lint/tests') -Force | Out-Null
    Write-Utf8File (Join-Path $shared 'lint/rules/L-900.yaml') "id: L-900`nlang: cpp`nseverity: error`npattern: 'SHARED_BAD'`nmessage: 汎用ルールのテスト`n"
    Write-Utf8File (Join-Path $shared 'lint/tests/L-900_bad.cpp') "int x = SHARED_BAD;`n"
    Write-Utf8File (Join-Path $shared 'lint/tests/L-900_good.cpp') "int x = 0;`n"
    $r = Invoke-Script (Join-Path $tools 'lint/test-rules.ps1') -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match 'OK  L-900') '汎用ナレッジのLintルールも検出テストされる' $r.Out
    Copy-Item (Join-Path $work 'lint/rules/L-001.yaml') (Join-Path $shared 'lint/rules/L-001.yaml')
    $r = Invoke-Script (Join-Path $tools 'lint/run-lint.ps1') @('-Scope', 'All') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match '重複') '案件と汎用でルールIDが重複したら止める' $r.Out
    Remove-Item (Join-Path $shared 'lint/rules/L-001.yaml')

    $proposal = Join-Path $work 'knowledge/inbox/KP-0004.md'
    Write-Utf8File $proposal ((Read-Utf8File (Join-Path $repo 'samples/knowledge/inbox/KP-0001.md')) -replace 'KP-0001', 'KP-0004')
    $proposalBefore = Read-Utf8File $proposal
    $failingHooks = Join-Path $tmp 'failing-hooks'
    $failingHook = Join-Path $failingHooks 'pre-commit'
    Write-Utf8File $failingHook "#!/bin/sh`nexit 1`n"
    if ([System.IO.Path]::DirectorySeparatorChar -eq '/') { & chmod +x $failingHook }
    foreach ($destination in @($shared, $work)) {
        Write-Utf8File (Join-Path $destination 'staged-note.txt') '別の作業のステージ済み変更'
        Invoke-Git $destination add -- staged-note.txt
    }
    $sharedHead = & git -C $shared rev-parse HEAD
    Invoke-Git $shared config core.hooksPath $failingHooks
    $r = Invoke-Script (Join-Path $tools 'apply-knowledge.ps1') @('-Path', $proposal, '-Date', '2026-12-06', '-Commit') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match '汎用ナレッジの反映に失敗' -and (Read-Utf8File $proposal) -eq $proposalBefore -and -not (Test-Path (Join-Path $shared 'findings/G-0003.md')) -and (& git -C $shared rev-parse HEAD) -eq $sharedHead -and @(& git -C $shared status --porcelain -- findings rejected.md).Count -eq 0) '共有側のコミットに失敗した場合は共有の変更を戻し、提案を未反映のまま保つ' ($r.Out + $r.Err)
    Invoke-Git $shared config --unset core.hooksPath
    Invoke-Git $work config core.hooksPath $failingHooks
    $r = Invoke-Script (Join-Path $tools 'apply-knowledge.ps1') @('-Path', $proposal, '-Date', '2026-12-06', '-Commit') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match '案件側の反映に失敗' -and (Read-Utf8File $proposal) -eq $proposalBefore -and (Test-Path (Join-Path $shared 'findings/G-0003.md'))) '共有側の成功後に案件側が失敗しても、同じ提案を再実行できる' ($r.Out + $r.Err)
    Invoke-Git $work config --unset core.hooksPath
    $sharedHead = & git -C $shared rev-parse HEAD
    $r = Invoke-Script (Join-Path $tools 'apply-knowledge.ps1') @('-Path', $proposal, '-Date', '2026-12-06', '-Commit') -WorkDir $work
    Assert ($r.Code -eq 0 -and (Read-Frontmatter (Read-Utf8File $proposal)).Meta['status'] -eq '判断済み' -and (& git -C $shared rev-parse HEAD) -eq $sharedHead -and -not (Test-Path (Join-Path $shared 'findings/G-0004.md'))) '再実行で案件側だけを確定し、汎用ナレッジを二重登録しない' ($r.Out + $r.Err)

    foreach ($destination in @($shared, $work)) {
        Assert ((& git -C $destination diff --cached --name-only -- staged-note.txt) -eq 'staged-note.txt') 'ナレッジの再試行でも無関係なステージ済みファイルを保つ'
        Invoke-Git $destination reset -q -- staged-note.txt
        Remove-Item -LiteralPath (Join-Path $destination 'staged-note.txt')
    }

    # ------------------------------------------------------------ Lint
    Write-Output 'lint'
    $r = Invoke-Script (Join-Path $tools 'lint/test-rules.ps1') -WorkDir $work
    Assert ($r.Code -eq 0) 'ルールの検出テストが通る' $r.Out
    $r = Invoke-Script (Join-Path $tools 'lint/run-lint.ps1') @('-Scope', 'All') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match '02_変更後/EC/src/config/loader\.cpp') '全体を見ると、既存コードの違反も検出する' $r.Out
    Assert ($r.Out -notmatch '01_変更前') '01_変更前 は対象外' $r.Out
    $r = Invoke-Script (Join-Path $tools 'lint/run-lint.ps1') @('-Scope', 'BeforeAfter') -WorkDir $work
    Assert ($r.Code -eq 0) '変更前後で同じなら、既存コードの違反は出さない（ベースラインは使わない）' $r.Out
    Invoke-Git $work add -A
    Invoke-Git $work commit -q -m '[HARNESS] lint' --no-verify
    Add-Content -LiteralPath (Join-Path $work '02_変更後/EC/src/config/loader.cpp') -Value "void More(HANDLE h) { WaitForSingleObject(h, INFINITE); }" -Encoding UTF8
    $r = Invoke-Script (Join-Path $tools 'lint/run-lint.ps1') @('-Scope', 'Changed') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match 'L-001') '追加した行の新しい違反を検出する' $r.Out
    Add-Content -LiteralPath (Join-Path $work '02_変更後/EC/src/config/loader.cpp') -Value "// lint-ignore L-001`nvoid More2(HANDLE h) { WaitForSingleObject(h, INFINITE); }" -Encoding UTF8
    $r = Invoke-Script (Join-Path $tools 'lint/run-lint.ps1') @('-Scope', 'Changed') -WorkDir $work
    Assert ($r.Out -match 'SUPPRESS') '理由のない抑制コメントを検出する' $r.Out
    Invoke-Git $work checkout -- 02_変更後/EC/src/config/loader.cpp


    # ------------------------------------------------------------ ソースの形式（文字コード・改行）
    Write-Output 'source format'
    $sjis = Get-Cp932Encoding
    $encBefore = Join-Path $work '01_変更前/EC/src/enc/a.cpp'
    $encAfter = Join-Path $work '02_変更後/EC/src/enc/a.cpp'
    $encText = "// 設定の読み込み`r`nint Load()`r`n{`r`n    return 0;`r`n}`r`n"
    foreach ($p in @($encBefore, $encAfter)) { New-Item -ItemType Directory -Path (Split-Path -Parent $p) -Force | Out-Null; [System.IO.File]::WriteAllText($p, $encText, $sjis) }
    $fmt = Get-SourceFormat $encBefore
    Assert ($fmt.Encoding -eq 'cp932' -and $fmt.Newline -eq 'crlf') 'Shift_JIS と CRLF を見分ける' ($fmt | Out-String)
    Assert ((Read-SourceText $encBefore) -match '設定の読み込み') 'Shift_JIS のソースを文字化けせずに読む'
    Invoke-Git $work add -A
    Invoke-Git $work commit -q -m '[HARNESS] enc' --no-verify
    $cs = Join-Path $tools 'lint/check-source.ps1'
    [System.IO.File]::WriteAllText($encAfter, ($encText -replace '0;', '1;'), (New-Object System.Text.UTF8Encoding($false)))
    $r = Invoke-Script $cs @('-Scope', 'Changed') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match '\[文字コード\].*cp932.*utf8') 'Shift_JIS のファイルを UTF-8 で保存し直したら見つける' $r.Out
    [System.IO.File]::WriteAllText($encAfter, (($encText -replace '0;', '1;') -replace "`r`n", "`n"), $sjis)
    $r = Invoke-Script $cs @('-Scope', 'Changed') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match '\[改行\].*crlf.*lf') 'CRLF を LF にしたら見つける' $r.Out
    [System.IO.File]::WriteAllText($encAfter, ($encText -replace '0;', '1;'), $sjis)
    $r = Invoke-Script $cs @('-Scope', 'Changed') -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -notmatch '修正コメント') '文字コードと改行を保てば合格（修正コメントの形はハーネスでは確かめない）' $r.Out
    [System.IO.File]::WriteAllText($encAfter, ($encText -replace '    return 0;', '    WaitForSingleObject(h, INFINITE); // 待つ'), $sjis)
    $r = Invoke-Script (Join-Path $tools 'lint/run-lint.ps1') @('-Scope', 'Changed') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match 'a\.cpp:4: \[L-001\]') '独自Lint が Shift_JIS のソースを読める' $r.Out
    $newF = Join-Path $work '02_変更後/EC/src/enc/b.cpp'
    [System.IO.File]::WriteAllText($newF, "// 新しいファイル`r`nint B() { return 0; }`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $r = Invoke-Script $cs @('-Scope', 'Changed') -WorkDir $work
    Assert ($r.Out -match 'b\.cpp:1: \[文字コード\] 新しいファイル') '新しいファイルが同じフォルダの既存のファイルと違う文字コードなら見つける' $r.Out
    [System.IO.File]::WriteAllText($newF, "// 新しいファイル`r`nint B() { return 0; }`r`n", $sjis)
    $r = Invoke-Script $cs @('-Scope', 'Changed') -WorkDir $work
    Assert ($r.Out -notmatch 'b\.cpp') '新しいファイルが同じフォルダのファイルに合わせていれば合格' $r.Out
    Remove-Item $newF
    Invoke-Git $work checkout -- 02_変更後/EC/src/enc/a.cpp

    # ------------------------------------------------------------ preToolUse フック
    Write-Output 'pre-tool-use'
    $hook = Join-Path $tools 'hooks/pre-tool-use.ps1'
    function New-Payload { param($name, $toolArgs, $cwd) return (@{ toolName = $name; toolArgs = $toolArgs; cwd = $cwd } | ConvertTo-Json -Compress -Depth 5) }
    $r = Invoke-Script $hook -StdIn (New-Payload 'edit' @{ path = 'knowledge/findings/F-0001.md' } $work) -WorkDir $work
    Assert ($r.Out -notmatch 'deny') 'ナレッジ本体の編集を止める（最小構成では止めない）' ($r.Out + $r.Err)
    $r = Invoke-Script $hook -StdIn (New-Payload 'create' @{ path = (Join-Path $work 'docs/design/new.html') } $work) -WorkDir $work
    Assert ($r.Out -notmatch 'deny') '設計書の作成を止める（絶対パス）（最小構成では止めない）' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'edit' @{ path = '02_変更後/EC/src/config/loader.cpp' } $work) -WorkDir $work
    Assert ($r.Out.Trim() -eq '{}') '通常のファイル編集は止めない' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'edit' (@{ path = 'knowledge/inbox/KP-0009.md' } | ConvertTo-Json -Compress) $work) -WorkDir $work
    Assert ($r.Out.Trim() -eq '{}') '引数がJSON文字列でも読める（inbox への提案は止めない）' $r.Out
    $patch = "*** Begin Patch`n*** Update File: 01_変更前/EC/src/config/loader.cpp`n@@`n+x`n*** End Patch"
    $r = Invoke-Script $hook -StdIn (New-Payload 'apply_patch' @{ input = $patch } $work) -WorkDir $work
    Assert ($r.Out -match 'deny') 'パッチ形式でも 01_変更前 の編集を止める' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'powershell' @{ command = 'powershell -File tools/apply-knowledge.ps1 -Path knowledge/inbox/KP-0001.md' } $work) -WorkDir $work
    Assert ($r.Out -notmatch 'deny') 'エージェントによるナレッジ反映を止める（最小構成では止めない）' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'bash' @{ command = 'git commit --no-verify -m x' } $work) -WorkDir $work
    Assert ($r.Out -notmatch 'deny') 'フックを無効にする操作を止める（最小構成では止めない）' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'bash' @{ command = 'echo x > knowledge/findings/F-0001.md' } $work) -WorkDir $work
    Assert ($r.Out -notmatch 'deny') 'シェルからのナレッジ本体への書き込みを止める（最小構成では止めない）' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'bash' @{ command = 'grep -l "module: 設定管理" knowledge/findings/*.md' } $work) -WorkDir $work
    Assert ($r.Out.Trim() -eq '{}') 'ナレッジの検索（読み取り）は止めない' $r.Out
    $wt1 = Join-Path $wt 'T-001'
    $r = Invoke-Script $hook -StdIn (New-Payload 'edit' @{ path = '02_変更後/EC/src/config/loader.cpp' } $wt1) -WorkDir $wt1
    Assert ($r.Out.Trim() -eq '{}') 'タスクの worktree で、修正するファイルは編集できる' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'edit' @{ path = '02_変更後/EC/src/app/main.cpp' } $wt1) -WorkDir $wt1
    Assert ($r.Out -match 'deny' -and $r.Out -match 'T-001') 'タスクの worktree で、修正するファイル以外の編集を止める' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'create' @{ path = 'tasks/escalations/T-001.md' } $wt1) -WorkDir $wt1
    Assert ($r.Out.Trim() -eq '{}') 'タスクの worktree で、エスカレーション票は作れる' $r.Out
    $snake = (@{ tool_name = 'Edit'; tool_input = @{ file_path = '01_変更前/EC/src/config/loader.cpp' }; cwd = $work } | ConvertTo-Json -Compress)
    $r = Invoke-Script $hook -StdIn $snake -WorkDir $work
    Assert ($r.Out -match 'deny') 'snake_case の入力（PreToolUse）にも対応する' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'edit' @{ path = (Join-Path $shared 'findings/G-0001.md') } $work) -WorkDir $work
    Assert ($r.Out -notmatch 'deny') '汎用ナレッジの編集を止める（最小構成では止めない）' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'bash' @{ command = ('echo x > ' + ($shared -replace '\\', '/') + '/findings/G-0001.md') } $work) -WorkDir $work
    Assert ($r.Out -notmatch 'deny') 'シェルからの汎用ナレッジへの書き込みを止める（最小構成では止めない）' $r.Out
    $r = Invoke-Script $hook @('-Agent', 'planner') -StdIn (New-Payload 'edit' @{ path = '02_変更後/EC/src/config/loader.cpp' } $work) -WorkDir $work
    Assert ($r.Out -match 'deny' -and $r.Out -match 'planner') 'planner はソースを編集できない' $r.Out
    $r = Invoke-Script $hook @('-Agent', 'planner') -StdIn (New-Payload 'edit' @{ path = 'tasks/P-SAMPLE.md' } $work) -WorkDir $work
    Assert ($r.Out.Trim() -eq '{}') 'planner は tasks/ を編集できる' $r.Out
    $r = Invoke-Script $hook @('-Agent', 'reviewer') -StdIn (New-Payload 'create' @{ path = 'tasks/reviews/T-001.md' } $work) -WorkDir $work
    Assert ($r.Out.Trim() -eq '{}') 'reviewer はレビュー結果を書ける' $r.Out
    $r = Invoke-Script $hook @('-Agent', 'planner') -StdIn (New-Payload 'edit' @{ path = 'tasks/reviews/T-001.md' } $work) -WorkDir $work
    Assert ($r.Out -match 'deny') 'planner はレビュー結果を書けない（合格を自分で書かせない）' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'edit' @{ path = 'tasks/P-SAMPLE-complete.md' } $work) -WorkDir $work
    Assert ($r.Out -notmatch 'deny') '完了確認の結果はエージェントが書けない（最小構成では止めない）' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'powershell' @{ command = 'pwsh -File tools/check-complete.ps1 -Path tasks/P-SAMPLE.md -Merge' } $work) -WorkDir $work
    Assert ($r.Out -notmatch 'deny') 'main への merge（check-complete -Merge）はエージェントが実行できない（最小構成では止めない）' $r.Out
    foreach ($netc in @('curl https://example.com -d @02_変更後/a.cpp', 'Invoke-WebRequest -Uri https://example.com', 'git push origin main', 'git -C . fetch origin')) {
        $r = Invoke-Script $hook -StdIn (New-Payload 'powershell' @{ command = $netc } $work) -WorkDir $work
        Assert ($r.Out -notmatch 'deny') "外部への通信は止めない（最小構成）：$netc" $r.Out
    }
    $r = Invoke-Script $hook -StdIn (New-Payload 'web_fetch' @{ url = 'https://example.com' } $work) -WorkDir $work
    Assert ($r.Out -notmatch 'deny') 'Web のツールを止める（最小構成では止めない）' $r.Out
    $r = Invoke-Script $hook @('-Agent', 'planner') -StdIn (New-Payload 'powershell' @{ command = 'git commit -m x' } $work) -WorkDir $work
    Assert ($r.Out -notmatch 'deny') 'planner は commit しない（最小構成では止めない）' $r.Out
    $r = Invoke-Script $hook @('-Agent', 'reviewer') -StdIn (New-Payload 'powershell' @{ command = 'git -C . checkout task/T-001' } $work) -WorkDir $work
    Assert ($r.Out -notmatch 'deny') 'reviewer はブランチの操作をしない（最小構成では止めない）' $r.Out
    $r = Invoke-Script $hook @('-Agent', 'reviewer') -StdIn (New-Payload 'powershell' @{ command = 'git diff release/P-SAMPLE...task/T-001' } $work) -WorkDir $work
    Assert ($r.Out.Trim() -eq '{}') 'reviewer は差分を見られる' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'powershell' @{ command = 'git commit -m "[T-001] x"' } $work) -WorkDir $work
    Assert ($r.Out.Trim() -eq '{}') 'implementer（エージェントの指定なし）は commit できる' $r.Out
    $r = Invoke-Script $hook -StdIn (New-Payload 'powershell' @{ command = 'pwsh -File tools/check-complete.ps1 -Path tasks/P-SAMPLE.md' } $work) -WorkDir $work
    Assert ($r.Out.Trim() -eq '{}') '完了確認（-Merge なし）はエージェントも実行できる' $r.Out
    $r = Invoke-Script $hook @('-Agent', 'reviewer') -StdIn (New-Payload 'edit' @{ path = 'tasks/P-SAMPLE.md' } $work) -WorkDir $work
    Assert ($r.Out -match 'deny') 'reviewer はレビュー結果以外を編集できない' $r.Out
    $cfgFile = Join-Path $work '.harness/config.json'
    $cfg = (Read-Utf8File $cfgFile) | ConvertFrom-Json
    $cfg | Add-Member -NotePropertyName hookLog -NotePropertyValue $true -Force
    Write-Utf8File $cfgFile ($cfg | ConvertTo-Json)
    $r = Invoke-Script $hook -StdIn (New-Payload 'edit' @{ path = '02_変更後/EC/src/config/loader.cpp' } $work) -WorkDir $work
    Assert ((Test-Path (Join-Path $work '.harness/hook-log.jsonl')) -and ((Read-Utf8File (Join-Path $work '.harness/hook-log.jsonl')) -match 'loader\.cpp')) 'hookLog を有効にすると入力を記録する'

    # ------------------------------------------------------------ postToolUse フック
    Write-Output 'post-tool-use'
    $post = Join-Path $tools 'hooks/post-tool-use.ps1'
    Copy-Item (Join-Path $here 'fixtures/tasks-ng.md') (Join-Path $work 'tasks/P-NG.md')
    $r = Invoke-Script $post -StdIn (New-Payload 'edit' @{ path = 'tasks/P-NG.md' } $work) -WorkDir $work
    Assert ($r.Out -match 'additionalContext' -and $r.Out -match 'T-101') 'エラーのあるタスクを編集したら修正を促す' ($r.Out + $r.Err)
    Remove-Item (Join-Path $work 'tasks/P-NG.md')
    $itOrig = Read-Utf8File (Join-Path $work 'tasks/P-SAMPLE-it.md')
    Write-Utf8File (Join-Path $work 'tasks/P-SAMPLE-it.md') ($itOrig -replace '\| IT-002 \| DD-002', '| IT-001 | DD-002')
    $r = Invoke-Script $post -StdIn (New-Payload 'edit' @{ path = 'tasks/P-SAMPLE-it.md' } $work) -WorkDir $work
    Assert ($r.Out -match 'additionalContext' -and $r.Out -match '重複') '結合テスト項目を編集したら check-it で確認する' ($r.Out + $r.Err)
    Write-Utf8File (Join-Path $work 'tasks/P-SAMPLE-it.md') $itOrig
    $r = Invoke-Script $post -StdIn (New-Payload 'edit' @{ path = 'tasks/P-SAMPLE.md' } $work) -WorkDir $work
    Assert ($r.Out.Trim() -eq '{}') '問題のないタスクでは何も返さない' ($r.Out + $r.Err)
    Add-Content -LiteralPath (Join-Path $work '02_変更後/EC/src/config/loader.cpp') -Value "void More(HANDLE h) { WaitForSingleObject(h, INFINITE); }" -Encoding UTF8
    $r = Invoke-Script $post -StdIn (New-Payload 'edit' @{ path = '02_変更後/EC/src/config/loader.cpp' } $work) -WorkDir $work
    Assert ($r.Out -match 'L-001') 'ソースを編集したらLintの新しい違反を伝える' ($r.Out + $r.Err)
    Invoke-Git $work checkout -- 02_変更後/EC/src/config/loader.cpp

    # ------------------------------------------------------------ 統合
    Write-Output 'integrate-tasks'
    $integ = Join-Path $tools 'integrate-tasks.ps1'
    $wt1 = Join-Path $wt 'T-001'
    Add-Content -LiteralPath (Join-Path $wt1 '02_変更後/EC/src/config/loader.cpp') -Value '// T-001 の変更' -Encoding UTF8
    Invoke-Git $wt1 commit -q -am '[T-001] タイムアウトを追加' -m 'Refs: DD-001'
    $r = Invoke-Script $integ @('-Path', 'tasks/P-SAMPLE.md') -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match 'レビュー結果 tasks/reviews/T-001.md がない') 'レビュー結果がなければ統合しない' ($r.Out + $r.Err)
    New-Item -ItemType Directory -Path (Join-Path $work 'tasks/reviews') -Force | Out-Null
    $review1 = Join-Path $work 'tasks/reviews/T-001.md'
    $firstCommit = Get-TaskCommit $work 'T-001'
    Write-Utf8File $review1 "---`ntask: T-001`ncommit: $firstCommit`n判定: 合格`n---`n"
    Add-Content -LiteralPath (Join-Path $wt1 '02_変更後/EC/src/config/loader.cpp') -Value '// 合格後の変更' -Encoding UTF8
    Invoke-Git $wt1 commit -q -am '[T-001] 合格後の変更' -m 'Refs: DD-001'
    $r = Invoke-Script $integ @('-Path', 'tasks/P-SAMPLE.md', '-Task', 'T-001') -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match '現在の先端と一致しません' -and (Read-Utf8File (Join-Path $work '02_変更後/EC/src/config/loader.cpp')) -notmatch '合格後の変更') '合格後のコミットは再レビューまで統合しない' $r.Out

    $inScopeCommit = Get-TaskCommit $work 'T-001'
    Write-Utf8File (Join-Path $wt1 'extra.txt') '範囲外のファイル'
    Invoke-Git $wt1 add -- extra.txt
    Invoke-Git $wt1 commit -qm '[T-001] 担当外の変更'
    $outsideCommit = Get-TaskCommit $work 'T-001'
    Write-Utf8File $review1 "---`ntask: T-001`ncommit: $outsideCommit`n判定: 合格`n---`n"
    $r = Invoke-Script $integ @('-Path', 'tasks/P-SAMPLE.md', '-Task', 'T-001') -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match '範囲外: T-001' -and -not (Test-Path (Join-Path $work 'extra.txt'))) '合格済みでも、担当外の差分は統合しない' $r.Out
    Invoke-Git $wt1 reset --hard $inScopeCommit
    Write-Utf8File $review1 "---`ntask: T-001`ncommit: $inScopeCommit`n判定: 合格`n---`n# レビュー結果`n"
    Write-Utf8File (Join-Path $wt1 'keep.txt') '未コミットの作業'
    Write-Utf8File (Join-Path $work 'tasks/reviews/T-003.md') "---`ntask: T-003`n判定: 差し戻し`n---`n# レビュー結果`n"
    $r = Invoke-Script $integ @('-Path', 'tasks/P-SAMPLE.md') -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match '統合: T-001') '合格したタスクを統合する' ($r.Out + $r.Err)
    Assert ($r.Out -match 'T-003（レビューの判定が「差し戻し」）') '差し戻しのタスクは統合しない' $r.Out
    $st = @{}; foreach ($t in (Get-TaskList (Join-Path $work 'tasks/P-SAMPLE.md')).Tasks) { $st[$t.Id] = $t.Status }
    Assert ($st['T-001'] -eq '完了') '統合したタスクの状態が完了になる'
    Assert ($r.Out -match 'worktree を削除できませんでした' -and (Test-Path (Join-Path $wt1 '.harness/current-task.json')) -and (Test-Path (Join-Path $wt1 'keep.txt'))) '片付けに失敗した worktree では作業とタスク設定を保持する' $r.Out
    Remove-Item -LiteralPath (Join-Path $wt1 'keep.txt')
    $r = Invoke-Script $integ @('-Path', 'tasks/P-SAMPLE.md', '-Task', 'T-001') -WorkDir $work
    Assert ($r.Code -eq 0 -and -not (Test-Path $wt1)) '完了済みタスクの worktree の片付けを再試行できる' $r.Out
    & git -C $work show-ref --verify --quiet refs/heads/task/T-001
    Assert ($LASTEXITCODE -ne 0) '統合したタスクのブランチが片付く'
    Assert ((@(& git -C $work log --format=%s) -join "`n") -match 'Merge task/T-001') '統合ブランチに merge されている'
    $r = Invoke-Script (Join-Path $tools 'schedule-tasks.ps1') @('-Path', 'tasks/P-SAMPLE.md', '-AsJson') -WorkDir $work
    $waves = @(); foreach ($w in ($r.Out | ConvertFrom-Json)) { $waves += $w }
    Assert ($waves.Count -ge 1 -and (@($waves[0].Tasks) -join ',') -eq 'T-002') 'T-001 が完了すると、ファイルが重なっていた T-002 が実行できる' $r.Out
    # run-checks は注意を出すだけで、止めない
    $wt3 = Join-Path $wt 'T-003'
    Write-Utf8File (Join-Path $wt3 '02_変更後/EC/src/config/log.cpp') "void Log() { WaitForSingleObject(h, INFINITE); }`n"
    $r = Invoke-Script (Join-Path $wt3 'tools/run-checks.ps1') -WorkDir $wt3
    Assert ($r.Code -eq 0 -and $r.Out -match '注意があります') 'run-checks は注意を出すが、止めない（終了コード 0）' ($r.Out + $r.Err)
    Assert ($r.Out -notmatch 'ビルド|cppcheck|静的解析') 'ビルドと静的解析は行わない' $r.Out
    $r = Invoke-Script (Join-Path $tools 'set-task-status.ps1') @('-Path', 'tasks/P-SAMPLE.md', '-Task', 'T-003', '-Status', '保留') -WorkDir $work
    $st = @{}; foreach ($t in (Get-TaskList (Join-Path $work 'tasks/P-SAMPLE.md')).Tasks) { $st[$t.Id] = $t.Status }
    Assert ($r.Code -eq 0 -and $st['T-003'] -eq '保留') '状態を手で「保留」にできる' ($r.Out + $r.Err)
    $csvPath = Join-Path $work 'tasks/metrics/P-SAMPLE.csv'
    Assert ((Test-Path $csvPath) -and ((Read-Utf8File $csvPath) -match 'T-003,保留,1,,false')) '保留にすると試行の記録が tasks/metrics に集まる'
    Assert (@(& git -C $work status --porcelain -- tasks/metrics).Count -eq 0) '試行の記録が commit されている'
    $r = Invoke-Script (Join-Path $tools 'set-task-status.ps1') @('-Path', 'tasks/P-SAMPLE.md', '-Task', 'T-003', '-Status', '途中') -WorkDir $work
    Assert ($r.Code -eq 1) '決められた値以外の状態にはできない' $r.Out

    # ------------------------------------------------------------ run-checks と測定の記録
    Write-Output 'run-checks / metrics'
    $r = Invoke-Script (Join-Path $tools 'schedule-tasks.ps1') @('-Path', 'tasks/P-SAMPLE.md', '-CreateWorktrees') -WorkDir $work
    $wt2 = Join-Path $wt 'T-002'
    Assert ($r.Code -eq 0 -and (Test-Path $wt2)) 'T-001 の完了後、T-002 の worktree を作れる' ($r.Out + $r.Err)
        Write-Utf8File (Join-Path $wt2 '02_変更後/EC/src/app/main.cpp') "void Run(HANDLE h)`n{`n    WaitForSingleObject(h, INFINITE);`n    Old(); // FAKE_WARN`n}`n"
    $r = Invoke-Script (Join-Path $wt2 'tools/run-checks.ps1') -WorkDir $wt2
    Assert ($r.Code -eq 0 -and $r.Out -match 'L-001') 'run-checks が独自Lintの注意を見つける' ($r.Out + $r.Err)
    Write-Utf8File (Join-Path $wt2 '02_変更後/EC/src/app/main.cpp') "void Run(HANDLE h)`n{`n    WaitForSingleObject(h, 5000);`n}`n"
    $r = Invoke-Script (Join-Path $wt2 'tools/run-checks.ps1') -WorkDir $wt2
    Assert ($r.Code -eq 0 -and $r.Out -match '注意はありません') '直したら注意がなくなる' ($r.Out + $r.Err)
    $mj = (Read-Utf8File (Join-Path $wt2 '.harness/metrics.json')) | ConvertFrom-Json
    Assert ($mj.attempts -eq 2 -and $mj.passedAt -eq 2) '試行回数と合格した回が記録される'
    Invoke-Git $wt2 add -A
    Invoke-Git $wt2 commit -q -m '[T-002] 呼び出し元でタイムアウトを処理' -m 'Refs: DD-002'
    $commit2 = Get-TaskCommit $work 'T-002'
    Write-Utf8File (Join-Path $work 'tasks/reviews/T-002.md') "---`ntask: T-002`ncommit: $commit2`n判定: 合格`n---`n# レビュー結果`n"
    $r = Invoke-Script $integ @('-Path', 'tasks/P-SAMPLE.md', '-Task', 'T-002') -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match '統合: T-002') 'T-002 を統合できる' ($r.Out + $r.Err)
    Assert ((Read-Utf8File $csvPath) -match 'T-002,完了,2,2,true') '統合すると試行の記録が tasks/metrics に集まる'
    $r = Invoke-Script (Join-Path $tools 'report-metrics.ps1') @('-Project', 'P-SAMPLE') -WorkDir $work
    Assert ($r.Out -match '注意なし率（3回以内）：50%' -and $r.Out -match '平均再実行回数：1 回' -and $r.Out -match '保留：1') '注意がなくなるまでの回数を集計できる' $r.Out

    # ------------------------------------------------------------ 完了確認と状況表示
    Write-Output 'check-complete / status'
    $cc = Join-Path $tools 'check-complete.ps1'
    $r = Invoke-Script $cc @('-Path', 'tasks/P-SAMPLE.md') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match '完了確認：未完了' -and $r.Out -match 'T-003（保留）') '残っているタスクがあれば未完了' ($r.Out + $r.Err)
    $r = Invoke-Script (Join-Path $tools 'status.ps1') -WorkDir $work
    Assert ($r.Out -match 'P-SAMPLE' -and $r.Out -match 'タスク定義：チェックOK' -and $r.Out -match '次にすること') '状況と次にすることを表示する' $r.Out
    Assert ($r.Out -match '次にすること：まとめ役.*/harness-run' -and $r.Out -notmatch '\.ps1') '途中の案件の次にすることは、まとめ役の実行（チャットの依頼で示す）' $r.Out
    # 状態だけを「完了」に書き換えても、統合した記録がなければ完了にならない
    Write-Utf8File (Join-Path $work 'tasks/reviews/T-003.md') "---`ntask: T-003`n判定: 合格`n---`n"
    Write-Utf8File (Join-Path $work 'tasks/reviews/T-004.md') "---`ntask: T-004`n判定: 合格`n---`n"
    $r = Invoke-Script (Join-Path $tools 'set-task-status.ps1') @('-Path', 'tasks/P-SAMPLE.md', '-Task', 'T-003,T-004', '-Status', '完了') -WorkDir $work
    $r = Invoke-Script $cc @('-Path', 'tasks/P-SAMPLE.md') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match 'T-003（完了だが、統合した記録がない）') '統合の記録がない「完了」を見つける' ($r.Out + $r.Err)
    Invoke-Git $work commit -q --allow-empty -m '[T-003] 処理時間のログを追加' -m 'Refs: DD-003' --no-verify
    Invoke-Git $work commit -q --allow-empty -m '[T-004] バージョンのログを追加' -m 'Refs: DD-004' --no-verify
    $r = Invoke-Script $cc @('-Path', 'tasks/P-SAMPLE.md') -WorkDir $work
    Assert ($r.Code -eq 1 -and $r.Out -match '× 結合テスト項目が作成済み') '結合テスト項目が作成済みでなければ未完了' ($r.Out + $r.Err)
    $r = Invoke-Script (Join-Path $tools 'status.ps1') @('-Project', 'P-SAMPLE') -WorkDir $work
    Assert ($r.Out -match '次にすること：結合テスト項目.*/harness-step-test-items') '次にすることは結合テスト項目の作成（チャットの依頼で示す）' $r.Out
    $itp = Join-Path $work 'tasks/P-SAMPLE-it.md'
    $itKeep = Read-Utf8File $itp
    Write-Utf8File $itp ($itKeep -replace '(## 要確認[^\n]*\n)なし', ('$1' + "- 切断時の動作が設計書にない"))
    $r = Invoke-Script (Join-Path $tools 'status.ps1') @('-Project', 'P-SAMPLE') -WorkDir $work
    Assert ($r.Out -match '要確認 1 件' -and $r.Out -match '次にすること：結合テスト項目に要確認が 1 件.*/harness-step-test-items') '結合テスト項目に要確認が残っていれば、答える依頼を示す' $r.Out
    Write-Utf8File $itp $itKeep
    Write-Utf8File $itp ((Read-Utf8File $itp) -replace 'status: 作成中', 'status: 作成済み')
    Invoke-Git $work add -A
    Invoke-Git $work commit -q -m '[TASKS] 残りを完了にする' --no-verify
    $r = Invoke-Script (Join-Path $tools 'status.ps1') @('-Project', 'P-SAMPLE') -WorkDir $work
    Assert ($r.Out -match '次にすること：完了確認.*/harness-complete') '全部終わったら、次にすることは完了確認（チャットの依頼で示す）' $r.Out
    # main への merge まで行う
    $r = Invoke-Script $cc @('-Path', 'tasks/P-SAMPLE.md', '-Report', '-Merge') -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match '完了確認：完了') 'すべて満たせば完了' ($r.Out + $r.Err)
    Assert ($r.Out -notmatch '静的解析|cppcheck') '完了確認に静的解析の項目はない' $r.Out
    Assert ((Get-CurrentBranch $work) -eq 'main' -and (@(& git -C $work log --format=%s -1) -join '') -match 'Merge release/P-SAMPLE') '-Merge で統合ブランチを main に merge する' ($r.Out + $r.Err)
    Assert ((Test-Path (Join-Path $work 'tasks/P-SAMPLE-complete.md')) -and ((Read-Utf8File (Join-Path $work 'tasks/P-SAMPLE-complete.md')) -match '結果：\*\*完了\*\*')) '完了確認の結果を残し、main に含める'
    Invoke-Git $work switch -q release/P-SAMPLE
    $r = Invoke-Script (Join-Path $tools 'doctor.ps1') -WorkDir $work
    Assert ($r.Out -match '診断：NG \d+ 件' -and $r.Out -match 'Git のフック') '環境を診断して結果を表示する' ($r.Out + $r.Err)
    Assert ($r.Out -notmatch 'ビルド') '診断にビルドの項目はない' $r.Out
    # Copilot CLI が、リポジトリの親のフォルダ（worktree も入る）を信頼しているか
    $ch = Join-Path $tmp 'copilot-home'
    Write-Utf8File (Join-Path $ch 'config.json') (@{ trusted_folders = @((Join-Path $tmp 'other')) } | ConvertTo-Json)
    $old = $env:COPILOT_HOME; $env:COPILOT_HOME = $ch
    $r1 = Invoke-Script (Join-Path $tools 'doctor.ps1') -WorkDir $work
    Write-Utf8File (Join-Path $ch 'config.json') (@{ trusted_folders = @($tmp) } | ConvertTo-Json)
    $r2 = Invoke-Script (Join-Path $tools 'doctor.ps1') -WorkDir $work
    $env:COPILOT_HOME = $old
    Assert ($r1.Out -match 'Copilot CLI の信頼.*信頼したフォルダにありません' -and $r2.Out -match 'Copilot CLI の信頼.*信頼済み') '診断で、Copilot CLI がリポジトリの親のフォルダを信頼しているかを確かめる' ($r1.Out + $r2.Out)

    # ------------------------------------------------------------ 導入と案件の開始
    Write-Output 'install-harness / new-project'
    $target = Join-Path $tmp 'target'
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    Invoke-Git $target init -q -b main
    Write-Utf8File (Join-Path $target 'README.md') "対象のリポジトリ`n"
    Invoke-Git $target add -A
    Invoke-Git $target commit -q -m 'init'
    $installer = Join-Path $repo 'tools/install-harness.ps1'
    $r = Invoke-Script $installer @('-Target', $target) -WorkDir $repo
    Assert ($r.Code -eq 0) 'ハーネスを対象のリポジトリに入れられる' ($r.Out + $r.Err)
    $must = @('AGENTS.md', '.github/hooks/harness.json', '.github/agents/planner.agent.md', '.github/skills/harness-step-impact/SKILL.md', '.github/skills/harness-guide/SKILL.md', 'tools/run-checks.ps1', 'tools/check-complete.ps1', 'templates/design-doc.html', 'templates/harness-config.json', 'lint/rules/L-001.yaml', 'docs/harness/operation-manual.md', 'docs/harness/user-guide.html', 'docs/harness/images/project-flow.svg', 'knowledge/inbox/.gitkeep', 'tasks/.gitkeep')
    $missing = @($must | Where-Object { -not (Test-Path (Join-Path $target $_)) })
    Assert ($missing.Count -eq 0) '必要なファイルがコピーされる' ($missing -join ', ')
    Assert (-not (Test-Path (Join-Path $target 'samples')) -and -not (Test-Path (Join-Path $target 'tests'))) 'サンプルとテストはコピーしない'
    Assert ((Read-Utf8File (Join-Path $target '.gitignore')) -match '\.harness/') '.gitignore に .harness/ が入る'
    Write-Utf8File (Join-Path $target 'AGENTS.md') "書き換えた`n"
    Write-Utf8File (Join-Path $target '.github/copilot-instructions.md') "案件で書き換えた`n"
    $r = Invoke-Script $installer @('-Target', $target) -WorkDir $repo
    Assert ((Read-Utf8File (Join-Path $target 'AGENTS.md')) -match '書き換えた' -and $r.Out -match '残した') 'もう一度入れても、既にあるファイルは上書きしない' $r.Out
    Write-Utf8File (Join-Path $target '.github/skills/run/SKILL.md') "---`nname: run`n---`nold`n"
    Write-Utf8File (Join-Path $target '.github/prompts/run.prompt.md') "old`n"
    Write-Utf8File (Join-Path $target '.github/prompts/next.prompt.md') "old`n"
    $r = Invoke-Script $installer @('-Target', $target, '-Update') -WorkDir $repo
    Assert ((Read-Utf8File (Join-Path $target 'AGENTS.md')) -notmatch '書き換えた') '-Update でハーネスのファイルを新しい版にする' $r.Out
    Assert (-not (Test-Path (Join-Path $target '.github/skills/run')) -and $r.Out -match '/run（今は /harness-run）') '-Update で、名前を変える前のスキルを片付ける（同じ依頼が2つ出ない）' $r.Out
    Assert (-not (Test-Path (Join-Path $target '.github/prompts')) -and (Test-Path (Join-Path $target '.github/skills/harness-run/SKILL.md'))) '-Update で以前の版の依頼（プロンプトファイル）を片付け、スキルにする' $r.Out
    Assert ((Read-Utf8File (Join-Path $target '.github/copilot-instructions.md')) -match '案件で書き換えた' -and -not (Test-Path (Join-Path $target 'lint/change-marker.json')) -and -not (Test-Path (Join-Path $target 'tools/set-author.ps1'))) '-Update でも案件で書き換えるファイルは残す（修正コメントの書式ファイルと担当者の設定は入らない）'
    Assert (-not (Test-Path (Join-Path $target 'lint/static-analysis.json')) -and -not (Test-Path (Join-Path $target 'tools/lint/run-static-analysis.ps1'))) '静的解析の仕組みは入らない'
    Assert (-not (Test-Path (Join-Path $target 'tools/build.ps1'))) 'ビルドの仕組みは入らない'
    $r = Invoke-Script (Join-Path $target 'tools/doctor.ps1') -WorkDir $target
    Assert ($r.Code -eq 0 -and $r.Out -match '(?s)Git のフック.*/harness-setup') '導入直後の診断で、フックを有効にするよう示す（チャットの依頼で。止めない）' $r.Out
    Invoke-Script (Join-Path $target 'tools/install-hooks.ps1') -WorkDir $target | Out-Null
    $r = Invoke-Script (Join-Path $target 'tools/doctor.ps1') -WorkDir $target
    Assert ($r.Out -match '\[OK\] Git のフック') 'フックを有効にすると診断が OK になる' $r.Out
    Invoke-Git $target add -A
    Invoke-Git $target commit -q -m '[HARNESS] ハーネスを導入' --no-verify
    $r = Invoke-Script (Join-Path $target 'tools/new-project.ps1') @('-Id', 'P-TEST', '-Name', 'テスト案件') -WorkDir $target
    Assert ($r.Code -eq 0 -and (Get-CurrentBranch $target) -eq 'release/P-TEST') '案件を始めると統合ブランチができる' ($r.Out + $r.Err)
    $made = @('docs/design/P-TEST.html', 'tasks/P-TEST.md', 'tasks/P-TEST-it.md', 'knowledge/projects/P-TEST.md')
    Assert (@($made | Where-Object { -not (Test-Path (Join-Path $target $_)) }).Count -eq 0) '設計書・タスク・結合テスト・案件MDのひな形ができる'
    Assert ((Read-Utf8File (Join-Path $target 'tasks/P-TEST.md')) -match 'project: P-TEST' -and (Read-Utf8File (Join-Path $target 'tasks/P-TEST.md')) -match 'docs/design/P-TEST.html') 'ひな形に案件IDと設計書のパスが入る'
    $r = Invoke-Script (Join-Path $target 'tools/check-design.ps1') @('-Path', 'docs/design/P-TEST.html') -WorkDir $target
    Assert ($r.Code -eq 0 -and $r.Out -match '作成中') 'ひな形の設計書はチェックに通る（作成中）' $r.Out
    $r = Invoke-Script (Join-Path $target 'tools/status.ps1') -WorkDir $target
    Assert ($r.Out -match 'P-TEST' -and $r.Out -match '設計の承認') '始めたばかりの案件の次にすることは設計の承認' $r.Out
    Assert ((Test-Path (Join-Path $target '01_変更前/.gitkeep')) -and (Test-Path (Join-Path $target '02_変更後/.gitkeep')) -and (Test-Path (Join-Path $target 'tasks/P-TEST-files.md'))) '変更前後のフォルダと対象ファイルの一覧ができる'

    # ------------------------------------------------------------ 変更前後のフォルダとまとめ役
    Write-Output 'add-system / copy-sources / run-project'
    $sys = Join-Path $tmp 'system'
    Write-Utf8File (Join-Path $sys 'EC/src/config/loader.cpp') "int Load(HANDLE h)`n{`n    WaitForSingleObject(h, INFINITE);`n    return 0;`n}`n"
    Write-Utf8File (Join-Path $sys 'EC/src/app/main.cpp') "int main()`n{`n    return Load(0);`n}`n"
    New-Item -ItemType Directory -Path (Join-Path $sys 'UI/src') -Force | Out-Null
    $r = Invoke-Script (Join-Path $target 'tools/add-system.ps1') @('-Name', 'EC', '-Path', (Join-Path $sys 'EC')) -WorkDir $target
    Assert ($r.Code -eq 0) '既存システムのソースの場所を登録できる' ($r.Out + $r.Err)
    $uiDir = Join-Path $tmp 'ui-repo'
    $r = Invoke-Script (Join-Path $target 'tools/add-system.ps1') @('-Name', 'UI', '-Path', $uiDir, '-Lang', 'csharp') -WorkDir $target
    Assert ($r.Code -eq 0 -and $r.Out -match 'まだありません' -and $r.Out -match 'csharp') 'フォルダがまだなくても、言語つきで登録できる（注意だけ）' ($r.Out + $r.Err)
    $sl = Get-SystemList $target
    Assert ($sl.Count -eq 2 -and ($sl | Where-Object { $_.Name -eq 'UI' }).Lang -eq 'csharp' -and ($sl | Where-Object { $_.Name -eq 'EC' }).Lang -eq '') '場所も言語も違うシステム（EC と UI）を並べて登録できる（文字列とオブジェクトの両方の書き方）'
    New-Item -ItemType Directory -Path (Join-Path $uiDir 'src') -Force | Out-Null
    Write-Utf8File (Join-Path $uiDir 'src/View.cs') "class View {}`n"
    $r = Invoke-Script (Join-Path $target 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'edit' @{ path = (Join-Path $uiDir 'src/View.cs') } $target) -WorkDir $target
    Assert ($r.Out -match 'deny' -and $r.Out -match 'UI') '別の場所にある UI のソースも編集を止める' $r.Out
    Invoke-Script (Join-Path $target 'tools/add-system.ps1') @('-Name', 'UI', '-Path', (Join-Path $sys 'UI'), '-Lang', 'csharp') -WorkDir $target | Out-Null
    Assert (@((Get-SystemRoots $target).Keys).Count -eq 2) '複数のシステムを登録できる'
    # 既存システムと 01_変更前 は編集できない
    $r = Invoke-Script (Join-Path $target 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'edit' @{ path = (Join-Path $sys 'EC/src/config/loader.cpp') } $target) -WorkDir $target
    Assert ($r.Out -match 'deny' -and $r.Out -match '既存システム') '既存システムのソースの編集を止める' $r.Out
    $r = Invoke-Script (Join-Path $target 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'edit' @{ path = '01_変更前/EC/src/config/loader.cpp' } $target) -WorkDir $target
    Assert ($r.Out -match 'deny') '01_変更前 の編集を止める' $r.Out
    $r = Invoke-Script (Join-Path $target 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'powershell' @{ command = 'pwsh -File tools/run-project.ps1 -Path tasks/P-TEST.md' } $target) -WorkDir $target
    Assert ($r.Out -notmatch 'deny') 'まとめ役はエージェントが実行できない（最小構成では止めない）' $r.Out
    # 設計を承認し、まとめ役を Copilot CLI の代わりのテスト用エージェントで動かす
    $dp = Join-Path $target 'docs/design/P-TEST.html'
    Write-Utf8File $dp ((Read-Utf8File $dp) -replace 'content="作成中"', 'content="承認済み"')
    Invoke-Git $target add -A
    Invoke-Git $target commit -q -m '[DOCS] 設計を承認する'
    $psExe = (Get-Process -Id $PID).Path
    $cfgPath = Join-Path $target '.harness/config.json'
    $cfg = (Read-Utf8File $cfgPath) | ConvertFrom-Json
    $cfg | Add-Member -NotePropertyName agent -NotePropertyValue ([pscustomobject]@{ command = $psExe; args = @('-NoProfile', '-File', (Join-Path $here 'fixtures/fake-agent.ps1'), '{agent}', '{prompt}'); timeoutMinutes = 5; retryWaitSeconds = 0; maxParallel = 2 }) -Force
    Write-Utf8File $cfgPath ($cfg | ConvertTo-Json -Depth 5)
    $r = Invoke-Script (Join-Path $target 'tools/run-project.ps1') @('-Path', 'tasks/P-TEST.md') -WorkDir $target
    $runOut = $r.Out + $r.Err
    Assert ((Test-Path (Join-Path $target '01_変更前/EC/src/config/loader.cpp')) -and (Test-Path (Join-Path $target '02_変更後/EC/src/app/main.cpp'))) '影響調査の一覧から、変更前後のフォルダにコピーする' $runOut
    Assert (-not (Test-Path (Join-Path $target '01_変更前/UI/src/View.cs'))) '種別「追加」のファイルはコピーしない'
    $st = @{}; foreach ($t in (Get-TaskList (Join-Path $target 'tasks/P-TEST.md')).Tasks) { $st[$t.Id] = $t.Status }
    Assert ($st['T-001'] -eq '完了' -and $st['T-002'] -eq '完了') 'まとめ役が実装・レビュー・統合まで進める' $runOut
    Assert ($runOut -match 'レビュー: T-002 → 差し戻し' -and $st['T-002'] -eq '完了') '差し戻しは implementer に直させ、もう一度レビューする' $runOut
    Assert ($runOut -match '1回だけやり直します' -and $runOut -match 'レビュー: T-001 → 合格') 'エージェントが失敗して何も変わっていなければ、1回だけやり直す' $runOut
    $copyLog = Join-Path $target '01_変更前/コピー記録.csv'
    Assert ((Test-Path $copyLog) -and ((Read-Utf8File $copyLog) -match 'EC/src/config/loader\.cpp",".*system/EC/src/config/loader\.cpp",[0-9T:-]+,[0-9A-F]{64},')) 'コピー元・更新日時・ハッシュを記録する'
    Assert ($st['T-003'] -eq '保留' -and (Test-Path (Join-Path $target 'tasks/escalations/T-003.md'))) '差し戻しを2回直しても合格しなければ保留にし、エスカレーション票を残す' $runOut
    Assert ((Read-Utf8File (Join-Path $target '02_変更後/EC/src/config/loader.cpp')) -match 'T-001 の変更') '修正は 02_変更後 に入る'
    Assert ((Read-Utf8File (Join-Path $target '01_変更前/EC/src/config/loader.cpp')) -notmatch 'T-001') '01_変更前 は元のまま'
    $csv = Join-Path $target 'tasks/metrics/P-TEST-agents.csv'
    Assert ((Test-Path $csv) -and @(Get-TextLines (Read-Utf8File $csv) | Where-Object { $_ -match ',reviewer,' }).Count -ge 6) 'エージェントの呼び出しを記録する' $runOut
    Assert (@(Get-TextLines (Read-Utf8File $csv) | Where-Object { $_ -match ',planner,impact,0,\d+,impact@[0-9a-f]{12},[^,]*,[0-9a-f]+,run-project$' }).Count -ge 1) 'まとめ役も、決まった依頼の版・モデル・ハーネスの版を記録する' (Read-Utf8File $csv)
    Assert ($runOut -match '完了確認：未完了' -and $runOut -match 'T-003') '最後に完了確認と、人がすることを表示する' $runOut
    Assert ($r.Code -eq 2) '未完了なら終了コード 2' $runOut
    Assert ($runOut -match '○ 参考：独自Lint の注意') 'コピーしただけの既存コードの違反（INFINITE）は出さない' $runOut
    $r = Invoke-Script (Join-Path $target 'tools/lint/run-lint.ps1') @('-Scope', 'BeforeAfter') -WorkDir $target
    Assert ($r.Code -eq 0 -and $r.Out -notmatch 'L-001') '変更前後の比較では、変えた行だけを見る' $r.Out
    Write-Utf8File (Join-Path $target '02_変更後/EC/src/app/main.cpp') ((Read-Utf8File (Join-Path $target '02_変更後/EC/src/app/main.cpp')) + "void Wait(HANDLE h) { WaitForSingleObject(h, INFINITE); }`n")
    $r = Invoke-Script (Join-Path $target 'tools/lint/run-lint.ps1') @('-Scope', 'BeforeAfter') -WorkDir $target
    Assert ($r.Code -eq 1 -and $r.Out -match 'main\.cpp:\d+: \[L-001\]') '変えた行の違反は見つける（日本語のフォルダ名でも）' $r.Out
    Invoke-Git $target checkout -- 02_変更後/EC/src/app/main.cpp
    # 保留のタスクを人が直して再開する（-Retry）
    $wt3 = Get-TaskWorktreePath -Root $target -TaskId 'T-003'
    Write-Utf8File (Join-Path $wt3 '02_変更後/UI/src/View.cs') "// 人が直した`n"
    Invoke-Git $wt3 add -A
    Invoke-Git $wt3 commit -q -m '[T-003] 人が直した' -m 'Refs: DD-001'
    Write-Utf8File (Join-Path $target '.harness/fake-pass-T-003') ''
    $r = Invoke-Script (Join-Path $target 'tools/run-project.ps1') @('-Path', 'tasks/P-TEST.md', '-Retry', 'T-003') -WorkDir $target
    $st = @{}; foreach ($t in (Get-TaskList (Join-Path $target 'tasks/P-TEST.md')).Tasks) { $st[$t.Id] = $t.Status }
    Assert ($r.Out -match '再開: T-003' -and $st['T-003'] -eq '完了') '-Retry で保留のタスクを再開し、レビューから続ける' ($r.Out + $r.Err)
    Assert (-not (Test-Path (Join-Path $target 'tasks/escalations/T-003.md'))) '再開するとエスカレーション票を片付ける'
    $r = Invoke-Script (Join-Path $target 'tools/run-project.ps1') @('-Path', 'tasks/P-TEST.md', '-Retry', 'T-001') -WorkDir $target
    Assert ($r.Code -eq 1 -and $r.Out -match '保留ではありません') '保留でないタスクは再開できない' $r.Out
    $r = Invoke-Script (Join-Path $target 'tools/report-metrics.ps1') @('-Project', 'P-TEST') -WorkDir $target
    Assert ($r.Out -match 'エージェントの呼び出し') 'report-metrics でエージェントの呼び出し回数を見られる' $r.Out
    Write-Utf8File (Join-Path $target 'tasks/P-BAD.md') ((Read-Utf8File (Join-Path $target 'tasks/P-TEST.md')) -replace '02_変更後/EC/src/app/main.cpp', 'src/app/main.cpp')
    $r = Invoke-Script (Join-Path $target 'tools/check-tasks.ps1') @('-Path', 'tasks/P-BAD.md') -WorkDir $target
    Assert ($r.Code -eq 1 -and $r.Out -match '02_変更後/ の下') '修正するファイルは 02_変更後 の下に限る' $r.Out
    Remove-Item (Join-Path $target 'tasks/P-BAD.md')

    # ------------------------------------------------------------ チームの担当範囲と影響調査の記録
    Write-Output 'team profile / impact history'
    $tshared = Join-Path $tmp 'shared-team'
    $r = Invoke-Script (Join-Path $target 'tools/init-shared-knowledge.ps1') @('-Path', $tshared) -WorkDir $target
    Assert ($r.Code -eq 0 -and (Test-Path (Join-Path $tshared 'team')) -and (Test-Path (Join-Path $tshared 'impact'))) '汎用ナレッジに team/ と impact/ ができる' ($r.Out + $r.Err)
    # 調べすぎ（コピーしたが変えない）と後から追加を作る
    Write-Utf8File (Join-Path $sys 'EC/src/util.cpp') "int Util() { return 1; }`n"
    $fl = Join-Path $target 'tasks/P-TEST-files.md'
    $flText = Read-Utf8File $fl
    Write-Utf8File $fl ($flText -replace '(\| UI/src/View\.cs \|[^\r\n]*)', "`$1`n| EC/src/util.cpp | 変更 | DD-001 | 共通処理 |")
    $r = Invoke-Script (Join-Path $target 'tools/copy-sources.ps1') @('-Path', 'tasks/P-TEST-files.md') -WorkDir $target
    Assert ($r.Code -eq 0 -and (Test-Path (Join-Path $target '02_変更後/EC/src/util.cpp'))) '一覧に足したファイルをコピーする' ($r.Out + $r.Err)
    $logPath = Join-Path $target '01_変更前/コピー記録.csv'
    $lt = Read-Utf8File $logPath
    Write-Utf8File $logPath ([regex]::Replace($lt, '("EC/src/util\.cpp",.*,)([0-9T:-]+)(\r?\n)', { param($m) $m.Groups[1].Value + ([datetime]::Parse($m.Groups[2].Value).AddHours(2).ToString('yyyy-MM-ddTHH:mm:ss')) + $m.Groups[3].Value }))
    $r = Invoke-Script (Join-Path $target 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'powershell' @{ command = 'pwsh -File tools/record-impact.ps1 -Path tasks/P-TEST.md' } $target) -WorkDir $target
    Assert ($r.Out -notmatch 'deny') '影響調査の記録はエージェントが実行できない（最小構成では止めない）' $r.Out
    $r = Invoke-Script (Join-Path $target 'tools/record-impact.ps1') @('-Path', 'tasks/P-TEST.md') -WorkDir $target
    $imp = Join-Path $tshared 'impact/P-TEST.md'
    Assert ($r.Code -eq 0 -and (Test-Path $imp)) '影響調査の記録を汎用ナレッジに残す' ($r.Out + $r.Err)
    $impText = Read-Utf8File $imp
    Assert ($impText -match '\| EC/src/config/loader\.cpp \|[^\n]*\| 変更あり \|' -and $impText -match '\| UI/src/View\.cs \|[^\n]*\| 作成済み \|') '変えたファイルと作ったファイルを記録する' $impText
    Assert ($impText -match '\| EC/src/util\.cpp \|[^\n]*変更なし（調べすぎ）・後から追加 \|') '調べすぎと後から追加を記録する' $impText
    Assert ($impText -match 'unchanged: 1' -and $impText -match 'late: 1' -and $impText -match '## 振り返り') '振り返りの件数を残す' $impText
    Assert ((@(& git -C $tshared log --format=%s -1) -join '') -match 'P-TEST の影響調査の記録') '汎用ナレッジのリポジトリに commit する'
    $r = Invoke-Script (Join-Path $target 'tools/report-metrics.ps1') @('-Project', 'P-TEST') -WorkDir $target
    Assert ($r.Out -match '影響調査（1 案件）.*調べすぎ 1、後から追加 1') 'report-metrics で影響調査の振り返りを見られる' $r.Out
    $r = Invoke-Script (Join-Path $target 'tools/search-impact.ps1') @('-Keyword', 'loader,共通処理') -WorkDir $target
    Assert ($r.Out -match 'impact/P-TEST\.md' -and $r.Out -match 'loader\.cpp' -and $r.Out -match 'util\.cpp') '過去の影響調査をキーワードで検索できる' $r.Out
    Write-Utf8File $fl $flText
    Invoke-Git $target add -A
    Invoke-Git $target commit -q -m '[TASKS] テストの後片付け' --no-verify
    # チームの地図（planner が下書き → 人が反映）
    $draft = Join-Path $target 'knowledge/inbox/team-scope-draft.json'
    Write-Utf8File $draft '{ "team": "設定班", "own": ["EC/src/config/**"], "others": [ { "team": "UI班", "paths": ["EC/src/app/**", "UI/**"] } ], "exclude": ["EC/thirdparty/**"] }'
    $r = Invoke-Script (Join-Path $target 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'powershell' @{ command = 'pwsh -File tools/apply-team-profile.ps1 -Path knowledge/inbox/team-scope-draft.json' } $target) -WorkDir $target
    Assert ($r.Out -notmatch 'deny') 'チームの地図の反映はエージェントが実行できない（最小構成では止めない）' $r.Out
    $r = Invoke-Script (Join-Path $target 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'edit' @{ path = '.github/instructions/team.instructions.md' } $target) -WorkDir $target
    Assert ($r.Out -notmatch 'deny') '作られたチームの instructions はエージェントが編集できない（最小構成では止めない）' $r.Out
    $bad = Join-Path $target 'knowledge/inbox/team-scope-bad.json'
    Write-Utf8File $bad '{ "team": "設定班", "own": ["src/**"], "others": [], "exclude": [] }'
    $r = Invoke-Script (Join-Path $target 'tools/apply-team-profile.ps1') @('-Path', 'knowledge/inbox/team-scope-bad.json') -WorkDir $target
    Assert ($r.Code -eq 1 -and $r.Out -match 'システム名') 'システム名で始まらないパターンの地図は反映しない' $r.Out
    Remove-Item $bad
    $r = Invoke-Script (Join-Path $target 'tools/apply-team-profile.ps1') @('-Path', 'knowledge/inbox/team-scope-draft.json') -WorkDir $target
    Assert ($r.Code -eq 0 -and (Test-Path (Join-Path $tshared 'team/scope.json'))) '確認した下書きを汎用ナレッジの team/scope.json に反映する' ($r.Out + $r.Err)
    $ti = Join-Path $target '.github/instructions/team.instructions.md'
    Assert ((Test-Path $ti) -and (Read-Utf8File $ti) -match '他チーム（UI班）' -and (Read-Utf8File $ti) -match 'search-impact') 'チームの instructions を作り直す' $r.Out
    Write-Utf8File (Join-Path $target 'knowledge/inbox/team-features-draft.md') "# 機能の索引`n`n| 機能 | キーワード | 入口（関数・ファイル） | 関連ファイル | 根拠 |`n|---|---|---|---|---|`n| 設定の読み込み | 設定 | EC/src/config/loader.cpp の Load | EC/src/app/main.cpp | P-TEST |`n"
    $r = Invoke-Script (Join-Path $target 'tools/apply-team-profile.ps1') @('-Path', 'knowledge/inbox/team-features-draft.md') -WorkDir $target
    Assert ($r.Code -eq 0 -and (Read-Utf8File $ti) -match '設定の読み込み') '機能の索引も反映し、instructions に載せる' ($r.Out + $r.Err)
    $r = Invoke-Script (Join-Path $target 'tools/search-impact.ps1') @('-Keyword', '設定の読み込み', '-File', 'EC/src/app/main.cpp') -WorkDir $target
    Assert ($r.Out -match '他チーム（UI班）の範囲' -and $r.Out -match 'features\.md') 'ファイルがチームの地図のどこに入るかと、機能の索引を検索できる' $r.Out
    # 他チームの範囲のファイルを「変更」にすると止める
    $sp = Join-Path $target 'tasks/P-SCOPE-files.md'
    $head = "---`nproject: P-SCOPE`n---`n`n| ファイル | 種別 | 設計項目 | 理由 |`n|---|---|---|---|`n"
    Write-Utf8File $sp ($head + "| EC/src/config/loader.cpp | 変更 | DD-001 | x |`n| EC/src/app/main.cpp | 変更 | DD-001 | 呼び出し元 |`n`n## 他チームへの依頼`n| ファイル | チーム | 依頼内容 | 設計項目 |`n|---|---|---|---|`n| UI/src/View.cs | UI班 | 表示 | DD-001 |`n")
    $r = Invoke-Script (Join-Path $target 'tools/copy-sources.ps1') @('-Path', 'tasks/P-SCOPE-files.md', '-NoCommit') -WorkDir $target
    Assert ($r.Code -eq 0 -and $r.Out -match '注意: .*main\.cpp は UI班 の範囲' -and $r.Out -notmatch 'View\.cs') '他チームの範囲のファイルを「変更」にすると注意を出す（止めない。他チームへの依頼の表は読まない）' $r.Out
    Write-Utf8File $sp ($head + "| EC/src/app/main.cpp | 範囲外の変更 | DD-001 |  |`n")
    $r = Invoke-Script (Join-Path $target 'tools/copy-sources.ps1') @('-Path', 'tasks/P-SCOPE-files.md', '-NoCommit') -WorkDir $target
    Assert ($r.Code -eq 0 -and $r.Out -match '理由') '範囲外の変更に理由がなければ注意を出す' $r.Out
    Write-Utf8File $sp ($head + "| EC/src/app/main.cpp | 範囲外の変更 | DD-001 | UI班の山田さんの承認 |`n| EC/src/util.cpp | 変更 | DD-001 | 共通処理 |`n")
    $r = Invoke-Script (Join-Path $target 'tools/copy-sources.ps1') @('-Path', 'tasks/P-SCOPE-files.md', '-NoCommit') -WorkDir $target
    Assert ($r.Code -eq 0 -and $r.Out -match '範囲外の変更です' -and $r.Out -match 'util\.cpp はチームの担当範囲の地図.*にありません') '理由のある範囲外の変更は通し、地図にないファイルは注意を出す' $r.Out
    Write-Utf8File $sp ($head + "| EC/thirdparty/z.c | 変更 | DD-001 | x |`n")
    $r = Invoke-Script (Join-Path $target 'tools/copy-sources.ps1') @('-Path', 'tasks/P-SCOPE-files.md', '-NoCommit') -WorkDir $target
    Assert ($r.Code -eq 0 -and $r.Out -match '対象外') '対象外のファイルを「変更」にすると注意を出す' $r.Out
    Remove-Item $sp
    $cfgT = (Read-Utf8File $cfgPath) | ConvertFrom-Json
    $cfgT.PSObject.Properties.Remove('sharedKnowledge')
    Write-Utf8File $cfgPath ($cfgT | ConvertTo-Json -Depth 5)
    Remove-Item $ti
    Invoke-Git $target add -A
    Invoke-Git $target commit -q -m '[TASKS] テストの後片付け' --no-verify

    # ------------------------------------------------------------ 案件のリポジトリを作る（new-project -Dir）
    Write-Output 'setup-dialog'
    # 初期セットアップの入力画面：画面を出さずに値のファイルで保存する経路（チャットで答えた値と、テスト）
    $sr = Join-Path $tmp 'setup-repo'
    New-Item -ItemType Directory -Path $sr -Force | Out-Null
    Invoke-Git $sr init -q
    Write-Utf8File (Join-Path $sr '.harness/config.json') (@{ systems = @{ OLD = 'C:/old' }; agent = @{ maxParallel = 2 } } | ConvertTo-Json -Depth 5)
    $ecDir = Join-Path $tmp 'setup-src/EC'
    New-Item -ItemType Directory -Path $ecDir -Force | Out-Null
    $vf = Join-Path $tmp 'setup-values.json'
    Write-Utf8File $vf (@{ sharedKnowledge = (Join-Path $tmp 'setup-knowledge') } | ConvertTo-Json -Depth 5)
    $sd = Join-Path (Split-Path -Parent $here) 'tools/setup-dialog.ps1'
    $r = Invoke-Script $sd @('-Root', $sr, '-ValuesFile', $vf) -WorkDir $sr
    $scfg = (Read-Utf8File (Join-Path $sr '.harness/config.json')) | ConvertFrom-Json
    $sl = Get-SystemList $sr
    Assert ($r.Code -eq 0 -and -not $scfg.author -and $scfg.sharedKnowledge -and $scfg.agent.maxParallel -eq 2 -and -not (Test-Path (Join-Path $sr '.harness/ng-words.txt')) -and @($sl | Where-Object Name -eq 'OLD').Count -eq 1 -and $r.Out -notmatch '既存システム') '初期セットアップは汎用ナレッジだけを保存し、既存システムやほかの設定は触らない（NGワードのファイルも担当者名も作らない）' ($r.Out + $r.Err)
    Assert ((& git -C $sr config --get core.hooksPath) -eq '.githooks') '初期セットアップで Git のフックも有効にする'
    if (-not $IsWindows) {
        $r = Invoke-Script $sd @('-Root', $sr) -WorkDir $sr
        Assert ($r.Code -eq 2 -and $r.Out -match 'チャットで答えて') '入力画面を出せないときは、チャットで答えるよう返す（止まらない）' $r.Out
    }

    Write-Output 'new-project -Dir'
    $hcopy = Join-Path $tmp 'harness-copy'
    New-Item -ItemType Directory -Path $hcopy -Force | Out-Null
    foreach ($item in (Get-ChildItem -LiteralPath $repo -Force | Where-Object { $_.Name -ne '.git' -and $_.Name -ne '.harness' })) { Copy-Item -LiteralPath $item.FullName -Destination $hcopy -Recurse }
    Write-Utf8File (Join-Path $hcopy '.harness/config.json') (@{ systems = @{ EC = (Join-Path $sys 'EC') -replace '\\', '/' }; sharedKnowledge = 'C:/dummy' } | ConvertTo-Json -Depth 4)
    $projects = Join-Path $tmp 'projects'
    $r = Invoke-Script (Join-Path $hcopy 'tools/new-project.ps1') @('-Id', 'P-DIR', '-Name', '新しい案件', '-Dir', $projects) -WorkDir $hcopy
    $pr = Join-Path $projects 'P-DIR'
    Assert ($r.Code -eq 0 -and (Test-Path (Join-Path $pr '.git'))) '-Dir で案件のリポジトリを作る' ($r.Out + $r.Err)
    Assert ((Test-Path (Join-Path $pr 'tools/run-project.ps1')) -and (Test-Path (Join-Path $pr 'tasks/P-DIR.md')) -and (Test-Path (Join-Path $pr '02_変更後/.gitkeep'))) 'ハーネスとひな形が入る'
    Assert ((Get-CurrentBranch $pr) -eq 'release/P-DIR') '統合ブランチに切り替わる'
    Assert ((@(Get-SystemRoots $pr).Count -gt 0) -and (Read-Utf8File (Join-Path $pr '.harness/config.json')) -match 'system/EC') 'ハーネスのリポジトリの設定（既存システムの場所など）を引き継ぐ'
    Assert ((@(& git -C $pr config core.hooksPath) -join '') -eq '.githooks') 'Git のフックが有効になる'
    Assert ((@(& git -C $pr log --format=%s main) -join "`n") -match 'ハーネスを導入する') '導入を main に commit する'
    $r = Invoke-Script (Join-Path $hcopy 'tools/new-project.ps1') @('-Id', 'P-DIR', '-Name', 'x', '-Dir', $projects) -WorkDir $hcopy
    Assert ($r.Code -eq 1 -and $r.Out -match '空ではありません') '既にあるフォルダには作らない' $r.Out
    # 案件ごとに、既存システムのベースの場所を指定する
    $ecV2 = Join-Path $tmp 'system-v2/EC'
    Write-Utf8File (Join-Path $ecV2 'src/config/loader.cpp') "int Load() { return 2; }`n"
    $uiV2 = Join-Path $tmp 'system-v2/product-ui'
    $r = Invoke-Script (Join-Path $hcopy 'tools/new-project.ps1') @('-Id', 'P-DIR2', '-Name', '別の版の案件', '-Dir', $projects, '-System', "EC=$ecV2,UI=$uiV2|csharp") -WorkDir $hcopy
    $pr2 = Join-Path $projects 'P-DIR2'
    $sl2 = Get-SystemList $pr2
    $ec2 = $sl2 | Where-Object { $_.Name -eq 'EC' }; $ui2 = $sl2 | Where-Object { $_.Name -eq 'UI' }
    Assert ($r.Code -eq 0 -and $ec2.Path -match 'system-v2/EC$' -and $ui2.Lang -eq 'csharp' -and $r.Out -match 'UI = .*フォルダがまだありません') '案件ごとに既存システムのベースの場所を指定できる（フォルダがなくても注意だけ）' ($r.Out + $r.Err)
    Assert ((Read-Utf8File (Join-Path $hcopy '.harness/config.json')) -notmatch 'system-v2') 'ハーネスのリポジトリの既定の場所は変えない'
    $r = Invoke-Script (Join-Path $pr2 'tools/status.ps1') -WorkDir $pr2
    Assert ($r.Out -match '既存システム：EC = .*system-v2/EC' -and $r.Out -match 'UI = .*（csharp）［フォルダなし］') '状況の表示に、この案件の既存システムの場所が出る' $r.Out
    $r = Invoke-Script (Join-Path $pr2 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'edit' @{ path = (Join-Path $ecV2 'src/config/loader.cpp') } $pr2) -WorkDir $pr2
    Assert ($r.Out -match 'deny') '案件で指定した場所のソースも編集を止める' $r.Out
    $r = Invoke-Script (Join-Path $pr2 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'edit' @{ path = (Join-Path $sys 'EC/src/config/loader.cpp') } $pr2) -WorkDir $pr2
    Assert ($r.Out.Trim() -eq '{}') 'この案件で使わない既定の場所は、この案件のフックの対象外' $r.Out
    $r = Invoke-Script (Join-Path $pr2 'tools/add-system.ps1') @('-Name', 'EC', '-Path', (Join-Path $sys 'EC')) -WorkDir $pr2
    Assert ($r.Code -eq 0 -and ((Get-SystemList $pr2) | Where-Object { $_.Name -eq 'EC' }).Path -match '/system/EC$') '案件の途中で、案件のリポジトリの場所だけを変えられる' ($r.Out + $r.Err)
    # 案件を作る入力画面：画面を出さずに値のファイルで作る（チャットで答えた値と、テスト）
    $npv = Join-Path $tmp 'np-values.json'
    Write-Utf8File $npv (@{ id = 'P-DLG'; name = '入力画面の案件'; dir = $projects; systems = @(@{ name = 'EC'; path = $ecV2; lang = 'cpp' }, @{ name = 'NEWUI'; path = (Join-Path $tmp 'ui-x'); lang = 'csharp' }, @{ name = ''; path = '' }) } | ConvertTo-Json -Depth 5)
    $r = Invoke-Script (Join-Path $hcopy 'tools/new-project-dialog.ps1') @('-ValuesFile', $npv) -WorkDir $hcopy
    $dl = Get-SystemList (Join-Path $projects 'P-DLG')
    $hcfg = (Read-Utf8File (Join-Path $hcopy '.harness/config.json')) | ConvertFrom-Json
    Assert ($r.Code -eq 0 -and $dl.Count -eq 2 -and ($dl | Where-Object Name -eq 'NEWUI').Lang -eq 'csharp' -and -not ($dl | Where-Object Name -eq 'UI') -and $hcfg.projectDefaults.dir -eq $projects -and @($hcfg.projectDefaults.systems).Count -eq 2 -and -not $hcfg.projectDefaults.systems[0].path) '入力画面の値で案件を作り、既存システムは指定したものだけにする。作る場所とシステムの名前・言語を次のために覚える（場所は覚えない）' ($r.Out + $r.Err)
    Write-Utf8File $npv (@{ id = 'X-1'; name = ''; dir = $projects; systems = @(@{ name = 'E C'; path = 'C:/a' }) } | ConvertTo-Json -Depth 5)
    $r = Invoke-Script (Join-Path $hcopy 'tools/new-project-dialog.ps1') @('-ValuesFile', $npv) -WorkDir $hcopy
    Assert ($r.Code -eq 1 -and $r.Out -match '案件ID' -and $r.Out -match '案件名' -and $r.Out -match 'E C') '入力の誤りは、作る前にまとめて知らせる' $r.Out
    if (-not $IsWindows) {
        $r = Invoke-Script (Join-Path $hcopy 'tools/new-project-dialog.ps1') -WorkDir $hcopy
        Assert ($r.Code -eq 2 -and $r.Out -match 'チャットで答えて') '案件を作る入力画面を出せないときは、チャットで答えるよう返す' $r.Out
    }
    $r = Invoke-Script (Join-Path $hcopy 'tools/new-project.ps1') @('-Id', 'P-DIR3', '-Name', 'x', '-Dir', $projects, '-System', 'EC') -WorkDir $hcopy
    Assert ($r.Code -eq 1 -and $r.Out -match '名前=場所') '-System の書き方が違えば、作る前に知らせる' $r.Out

    # ------------------------------------------------------------ 設計項目ごとの承認と、設計の変更
    Write-Output 'approve-design / sync-design / step prompts'
    $pdp = Join-Path $pr 'docs/design/P-DIR.html'
    Write-Utf8File $pdp ((Read-Utf8File $pdp) -replace '</body>', "<section id=`"DD-002`" data-from=`"BD-001`">`n<h2>DD-002 呼び出し元の対応</h2>`n<p>呼び出し元でエラーを扱う。</p>`n</section>`n`n</body>")
    Invoke-Git $pr add -A
    Invoke-Git $pr commit -q -m '[DOCS] 設計を書く'
    $r = Invoke-Script (Join-Path $pr 'tools/run-project.ps1') @('-Path', 'tasks/P-DIR.md') -WorkDir $pr
    Assert ($r.Code -eq 0 -and $r.Out -match '承認済みの詳細設計') '承認済みの設計項目がなければ、まとめ役は進めるものがないと伝える' $r.Out
    $r = Invoke-Script (Join-Path $pr 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'powershell' @{ command = 'pwsh -File tools/approve-design.ps1 -Path docs/design/P-DIR.html -All' } $pr) -WorkDir $pr
    Assert ($r.Out -notmatch 'deny') '設計の承認はエージェントが実行できない（最小構成では止めない）' $r.Out
    $r = Invoke-Script (Join-Path $pr 'tools/approve-design.ps1') @('-Path', 'docs/design/P-DIR.html', '-Items', 'DD-001') -WorkDir $pr
    $ap = Get-DesignApprovals $pdp
    Assert ($r.Code -eq 0 -and $ap['DD-001'].Approval -eq '承認済み' -and $ap['DD-002'].Approval -eq '未承認' -and $ap['DD-001'].ApprovedHash) '設計項目ごとに承認し、承認したときの内容を記録する' ($r.Out + $r.Err)
    Assert ((@(& git -C $pr log --format=%s -1) -join '') -match '設計項目を承認する（DD-001）') '承認を commit する'
    Assert ((Get-UninvestigatedItems -Root $pr -DesignPath $pdp -FilesPath (Join-Path $pr 'tasks/P-DIR-files.md')) -join ',' -eq 'DD-001') '承認済みでまだ影響調査をしていない項目が分かる（書き方の例は数えない）'
    $pfl = Join-Path $pr 'tasks/P-DIR-files.md'
    Write-Utf8File $pfl ((Read-Utf8File $pfl) -replace '(\| ファイル \| 種別 \| 設計項目 \| 理由 \|\r?\n\|---\|---\|---\|---\|)', "`$1`n| EC/src/config/loader.cpp | 変更 | DD-001 | タイムアウト |`n| EC/src/app/main.cpp | 変更 | DD-002 | 呼び出し元 |")
    $r = Invoke-Script (Join-Path $pr 'tools/copy-sources.ps1') @('-Path', 'tasks/P-DIR-files.md', '-NoCommit') -WorkDir $pr
    Assert ($r.Code -eq 0 -and $r.Out -match 'DD-002 はまだ承認されていません') '未承認の設計項目のファイルには注意を出す（コピーはする）' $r.Out
    Write-Utf8File $pfl ((Read-Utf8File $pfl) -replace '\| EC/src/app/main\.cpp \| 変更 \| DD-002 \| 呼び出し元 \|\r?\n', '')
    $r = Invoke-Script (Join-Path $pr 'tools/copy-sources.ps1') @('-Path', 'tasks/P-DIR-files.md') -WorkDir $pr
    Assert ($r.Code -eq 0 -and (Test-Path (Join-Path $pr '02_変更後/EC/src/config/loader.cpp'))) '承認済みの設計項目のファイルはコピーする' ($r.Out + $r.Err)
    $ptf = Join-Path $pr 'tasks/P-DIR.md'
    $taskHead = "---`nproject: P-DIR`ndesign: docs/design/P-DIR.html`n---`n`n# タスク一覧`n"
    $t1 = "`n## T-001 タイムアウト`n- 状態: 未着手`n- 設計項目: DD-001`n- 修正するファイル:`n  - 02_変更後/EC/src/config/loader.cpp`n- 依存タスク: なし`n- 受け入れ条件:`n  - [ ] タイムアウトする`n- 検証方法: cppcheck、Lint`n- 参照した過去指摘: 該当なし（理由: テスト）`n"
    $t2 = "`n## T-002 呼び出し元`n- 状態: 未着手`n- 設計項目: DD-002`n- 修正するファイル:`n  - 02_変更後/EC/src/config/loader.cpp`n- 依存タスク: なし`n- 受け入れ条件:`n  - [ ] 扱う`n- 検証方法: cppcheck、Lint`n- 参照した過去指摘: 該当なし（理由: テスト）`n"
    Write-Utf8File $ptf ($taskHead + $t1 + $t2)
    $r = Invoke-Script (Join-Path $pr 'tools/check-tasks.ps1') @('-Path', 'tasks/P-DIR.md') -WorkDir $pr
    Assert ($r.Code -eq 1 -and $r.Out -match 'DD-002 はまだ承認されていません') '未承認の設計項目のタスクは作れない' $r.Out
    Write-Utf8File $ptf ($taskHead + $t1)
    $r = Invoke-Script (Join-Path $pr 'tools/check-tasks.ps1') @('-Path', 'tasks/P-DIR.md') -WorkDir $pr
    Assert ($r.Code -eq 0 -and $r.Out -match '未承認の設計項目.*DD-002') '承認済みの項目だけでタスク定義が通り、未承認の項目は注意を出す' $r.Out
    $r = Invoke-Script (Join-Path $pr 'tools/sync-design.ps1') @('-Path', 'tasks/P-DIR.md', '-Mark') -WorkDir $pr
    Assert ($r.Code -eq 0 -and (Get-TaskList $ptf).Tasks[0].DesignStamp -match '^DD-001@[0-9a-f]{12}$') '計画したときの設計の内容をタスクに記録する' ($r.Out + $r.Err)
    Write-Utf8File $pdp ((Read-Utf8File $pdp) -replace '(<h2>DD-001[^<]*</h2>)', "`$1`n<p>タイムアウトは10秒にする。</p>")
    Invoke-Git $pr add -A
    Invoke-Git $pr commit -q -m '[DOCS] 設計を変える'
    Assert ((Get-DesignApprovals $pdp)['DD-001'].Approval -eq '変更あり') '承認後に中身が変わった設計項目は「変更あり」になる'
    $r = Invoke-Script (Join-Path $pr 'tools/sync-design.ps1') @('-Path', 'tasks/P-DIR.md', '-Mark') -WorkDir $pr
    $tk = (Get-TaskList $ptf).Tasks[0]
    Assert ($tk.Status -eq '要確認' -and $tk.PrevStatus -eq '未着手' -and $r.Out -match 'DD-001') '設計項目が変わったら、そのタスクを「要確認」にし、元の状態を残す' $r.Out
    $r = Invoke-Script (Join-Path $pr 'tools/check-tasks.ps1') @('-Path', 'tasks/P-DIR.md') -WorkDir $pr
    Assert ($r.Code -eq 0) '要確認のタスクがあっても、タスク定義のチェックは通る' $r.Out
    $r = Invoke-Script (Join-Path $pr 'tools/sync-design.ps1') @('-Path', 'tasks/P-DIR.md', '-Confirm', 'T-001') -WorkDir $pr
    Assert ($r.Code -eq 1 -and $r.Out -match '承認し直して') '承認し直す前は、見直しを終えられない' $r.Out
    $r = Invoke-Script (Join-Path $pr 'tools/check-complete.ps1') @('-Path', 'tasks/P-DIR.md') -WorkDir $pr
    Assert ($r.Code -eq 1 -and $r.Out -match 'DD-001：変更あり' -and $r.Out -match 'DD-002：未承認') '完了確認は、すべての設計項目の承認と、承認後の変更がないことを確かめる' $r.Out
    Invoke-Script (Join-Path $pr 'tools/approve-design.ps1') @('-Path', 'docs/design/P-DIR.html', '-Items', 'DD-001') -WorkDir $pr | Out-Null
    $r = Invoke-Script (Join-Path $pr 'tools/sync-design.ps1') @('-Path', 'tasks/P-DIR.md', '-Confirm', 'T-001') -WorkDir $pr
    $tk = (Get-TaskList $ptf).Tasks[0]
    Assert ($r.Code -eq 0 -and $tk.Status -eq '未着手' -and -not $tk.PrevStatus -and $tk.DesignStamp -eq "DD-001@$((Get-DesignApprovals $pdp)['DD-001'].Hash)") '承認し直したら見直しを終え、元の状態と新しい設計の内容に戻す' ($r.Out + $r.Err)
    # 工程ごとの決まった依頼
    $sp = Get-StepPrompt -Root $pr -Step 'plan' -Values @{ project = 'P-DIR' }
    Assert ($sp.Agent -eq 'planner' -and $sp.Text -match '工程: plan' -and $sp.Text -match 'tasks/P-DIR\.md' -and $sp.Text -notmatch '<案件ID>' -and $sp.Version -match '^plan@[0-9a-f]{12}$') '決まった依頼（スキル）に案件IDを入れ、版を付けて読める'
    $threw = $false; try { $null = Get-StepPrompt -Root $pr -Step 'implement' -Values @{ project = 'P-DIR' } } catch { $threw = $true }
    Assert $threw '依頼に入れる値が足りなければ止める'
    # Copilot ハーネス（VS Code の既定）はプロンプトファイルを読まないので、依頼はすべてスキル
    $steps = @(Get-ChildItem (Join-Path $pr '.github/skills') -Directory | Where-Object { (Read-Utf8File (Join-Path $_.FullName 'SKILL.md')) -match '(?m)^disable-model-invocation:\s*true' })
    $bad = @($steps | Where-Object { $a = (Get-StepPrompt -Root $pr -Step $_.Name -Values @{ project = 'P-DIR'; task = 'T-001' }).Agent; -not $a -or -not (Test-Path (Join-Path $pr ".github/agents/$a.agent.md")) })
    Assert ($bad.Count -eq 0 -and $steps.Count -ge 20 -and -not (Test-Path (Join-Path $pr '.github/prompts'))) 'すべての依頼がスキルで、あるエージェントが指定されている（プロンプトファイルはない）' (($bad | ForEach-Object Name) -join ', ')
    $nameBad = @(Get-ChildItem (Join-Path $pr '.github/skills') -Directory | Where-Object { (Read-Frontmatter (Read-Utf8File (Join-Path $_.FullName 'SKILL.md'))).Meta['name'] -ne $_.Name })
    $hidden = @(Get-ChildItem (Join-Path $pr '.github/skills') -Directory | Where-Object { $t = Read-Utf8File (Join-Path $_.FullName 'SKILL.md'); $t -notmatch '(?m)^disable-model-invocation:\s*true' -and $t -notmatch '(?m)^user-invocable:\s*false' })
    $noPrefix = @(Get-ChildItem (Join-Path $pr '.github/skills') -Directory | Where-Object { $_.Name -notlike 'harness-*' })
    Assert ($noPrefix.Count -eq 0) 'スキルの名前は harness- で始まる（このハーネスのものだと分かる）' (($noPrefix | ForEach-Object Name) -join ', ')
    Assert ($nameBad.Count -eq 0 -and $hidden.Count -eq 0) 'スキルの name はフォルダ名と同じ。エージェントが中で使うスキルは / の候補に出さない' ((@($nameBad) + @($hidden) | ForEach-Object Name) -join ', ')
    # Copilot ハーネスが読む項目だけを書く（読まない項目があると、読み込みに失敗するおそれがある）
    $okKeys = @('name', 'description', 'argument-hint', 'user-invocable', 'disable-model-invocation', 'context')
    $badKeys = @()
    foreach ($d in (Get-ChildItem (Join-Path $pr '.github/skills') -Directory)) { foreach ($k in (Read-Frontmatter (Read-Utf8File (Join-Path $d.FullName 'SKILL.md'))).Meta.Keys) { if ($okKeys -notcontains $k) { $badKeys += "$($d.Name):$k" } } }
    $hookBad = @(Get-ChildItem (Join-Path $pr '.github/agents') -Filter *.agent.md | Where-Object { $t = Read-Utf8File $_.FullName; $t -match '(?m)^hooks:' -and ($t -notmatch '(?m)^\s+powershell: pwsh -NoProfile -ExecutionPolicy Bypass -File tools/hooks/pre-tool-use\.ps1 -Agent' -or $t -match '(?m)^\s+windows:') })
    Assert ($badKeys.Count -eq 0 -and $hookBad.Count -eq 0) 'スキルは決まった項目だけ。エージェントごとのフックは Copilot の形（bash / powershell）' (($badKeys + @($hookBad | ForEach-Object Name)) -join ', ')
    # 人とのやり取りはメインのエージェント、スクリプトの実行は operator（サブエージェントの質問は人に届かない）
    $roleBad = @()
    foreach ($o in @('harness-start', 'harness-setup', 'harness-systems', 'harness-new-project', 'harness-approve', 'harness-run', 'harness-step-integrate', 'harness-complete', 'harness-apply-knowledge', 'harness-update')) {
        $t = Read-Utf8File (Join-Path $pr ".github/skills/$o/SKILL.md")
        if ($t -notmatch '【メイン】' -or $t -notmatch '【operator】' -or $t -notmatch 'operator は人に質問せず') { $roleBad += $o }
    }
    foreach ($o in @('harness-step-impact', 'harness-step-tasks', 'harness-step-test-items', 'harness-step-design-change', 'harness-step-worktrees', 'harness-step-implement', 'harness-step-review', 'harness-design-review', 'harness-knowledge', 'harness-team-map')) {
        if ((Read-Utf8File (Join-Path $pr ".github/skills/$o/SKILL.md")) -notmatch '任されたエージェントは人に質問しません') { $roleBad += $o }
    }
    foreach ($o in @('harness-approve', 'harness-complete')) {
        $t = Read-Utf8File (Join-Path $pr ".github/skills/$o/SKILL.md")
        if ($t -notmatch '【メイン】[^\n]*しますか？」と聞く') { $roleBad += "$o（確認）" }
    }
    Assert ($roleBad.Count -eq 0) '人に聞くことと「はい」の確認はメインのエージェントが行い、任されたエージェントは人に質問しない' ($roleBad -join ', ')
    $st = Read-Utf8File (Join-Path $pr '.github/skills/harness-start/SKILL.md')
    Assert ($st -match '【まずこれ】' -and $st -match 'サブエージェント') '/harness-start が入口で、担当のエージェントに任せる'
    # 人の操作はチャットの依頼から（PowerShell のコマンドを打たない）
    $ops = @('harness-start', 'harness-setup', 'harness-systems', 'harness-new-project', 'harness-approve', 'harness-run', 'harness-step-integrate', 'harness-complete', 'harness-apply-knowledge', 'harness-update')
    $missing = @(); $badRef = @()
    foreach ($o in $ops) {
        $f = Join-Path $pr ".github/skills/$o/SKILL.md"
        if (-not (Test-Path $f)) { $missing += $o; continue }
        $pt = Read-Utf8File $f
        if ((Get-StepPrompt -Root $pr -Step $o -Values @{ project = 'P-DIR'; task = 'T-001' }).Agent -ne 'operator') { $badRef += "$o（agent）" }
        foreach ($m in [regex]::Matches($pt, 'tools/([A-Za-z-]+)\.ps1')) { if (-not (Test-Path (Join-Path $pr "tools/$($m.Groups[1].Value).ps1"))) { $badRef += "$o → $($m.Value)" } }
    }
    Assert ($missing.Count -eq 0 -and $badRef.Count -eq 0) '人の操作ごとにチャットの依頼があり、あるスクリプトだけを使う' (($missing + $badRef) -join ', ')
    $ag = Read-Utf8File (Join-Path $pr '.github/agents/operator.agent.md')
    Assert (@($ops | Where-Object { $ag -notmatch "/$_\b" }).Count -eq 0) '操作役の一覧に、すべての依頼がある'
    # タスクの worktree には .harness/ の設定がない（Git に入れない）。元のリポジトリのものを使う
    $prwt = Join-Path $tmp 'pr-wt'
    Invoke-Git $pr worktree add -q -b tmp-wt $prwt
    $x = Invoke-Script (Join-Path $prwt 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'edit' @{ path = (Join-Path $sys 'EC/src/config/loader.cpp') } $prwt) -WorkDir $prwt
    Assert ($x.Out -match 'deny' -and (Get-HarnessConfig $prwt).systems) 'タスクの worktree でも、元のリポジトリの設定で既存システムを守る' $x.Out
    $pcfg = (Read-Utf8File (Join-Path $pr '.harness/config.json')) | ConvertFrom-Json
    $pcfg | Add-Member -NotePropertyName hookLog -NotePropertyValue $true -Force
    Write-Utf8File (Join-Path $pr '.harness/config.json') ($pcfg | ConvertTo-Json -Depth 5)
    $null = Invoke-Script (Join-Path $prwt 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'edit' @{ path = 'note2.txt' } $prwt) -WorkDir $prwt
    Assert ((Test-Path (Join-Path $pr '.harness/hook-log.jsonl')) -and -not (Test-Path (Join-Path $prwt '.harness/hook-log.jsonl'))) 'タスクの worktree のフックの記録は、元のリポジトリに残す（worktree は統合のあとで消える）'
    $pcfg.hookLog = $false
    Write-Utf8File (Join-Path $pr '.harness/config.json') ($pcfg | ConvertTo-Json -Depth 5)
    Invoke-Git $pr worktree remove --force $prwt
    Invoke-Git $pr branch -q -D tmp-wt
    $r = Invoke-Script (Join-Path $pr 'tools/hooks/pre-tool-use.ps1') @('-Agent', 'operator') -StdIn (New-Payload 'edit' @{ path = '.harness/setup-values.json' } $pr) -WorkDir $pr
    $r2 = Invoke-Script (Join-Path $pr 'tools/hooks/pre-tool-use.ps1') @('-Agent', 'operator') -StdIn (New-Payload 'edit' @{ path = 'docs/design/P-DIR.html' } $pr) -WorkDir $pr
    Assert ($r.Out -notmatch 'deny' -and $r2.Out -match 'deny') '操作役が直接編集できるのは .harness/ だけ（設計書はスクリプトで書く）' ($r.Out + $r2.Out)
    $okCmds = @("pwsh -NoProfile -ExecutionPolicy Bypass -File tools/approve-design.ps1 -Path docs/design/P-DIR.html -Items DD-001,DD-002",
        "pwsh -NoProfile -ExecutionPolicy Bypass -File tools/new-project.ps1 -Id P-1 -Name 'x' -Dir 'C:\dev\my projects' -System 'EC=C:\src\EC,UI=D:\ui|csharp'",
        "& ./tools/status.ps1")
    $ngCmds = @('git push origin main', "pwsh -File tools/status.ps1; git merge release/P-1", 'pwsh -File tools/status.ps1 && rm -rf x', 'Remove-Item -Recurse tasks', 'pwsh -Command "git merge x"')
    $bad = @()
    foreach ($cm in $okCmds) { $x = Invoke-Script (Join-Path $pr 'tools/hooks/pre-tool-use.ps1') @('-Agent', 'operator') -StdIn (New-Payload 'powershell' @{ command = $cm } $pr) -WorkDir $pr; if ($x.Out -match 'deny') { $bad += "止めた: $cm" } }
    foreach ($cm in $ngCmds) { $x = Invoke-Script (Join-Path $pr 'tools/hooks/pre-tool-use.ps1') @('-Agent', 'operator') -StdIn (New-Payload 'powershell' @{ command = $cm } $pr) -WorkDir $pr; if ($x.Out -notmatch 'deny') { $bad += "通した: $cm" } }
    Assert ($bad.Count -eq 0) '操作役のシェルは、ハーネスのスクリプトを1つ実行するコマンドだけを通す' ($bad -join ' / ')
    # VS Code の Local の実行環境（snake_case、ツール名が違う）でも同じように止める
    $snake = (@{ hook_event_name = 'PreToolUse'; tool_name = 'run_in_terminal'; tool_input = @{ command = 'git push origin main' }; cwd = $pr } | ConvertTo-Json -Compress -Depth 5)
    $x = Invoke-Script (Join-Path $pr 'tools/hooks/pre-tool-use.ps1') @('-Agent', 'operator') -StdIn $snake -WorkDir $pr
    $snake2 = (@{ hook_event_name = 'PreToolUse'; tool_name = 'replace_string_in_file'; tool_input = @{ filePath = (Join-Path $pr '01_変更前/EC/a.cpp'); oldString = 'a'; newString = 'b' }; cwd = $pr } | ConvertTo-Json -Compress -Depth 5)
    $x2 = Invoke-Script (Join-Path $pr 'tools/hooks/pre-tool-use.ps1') -StdIn $snake2 -WorkDir $pr
    Assert ($x.Out -match 'deny' -and $x2.Out -match 'deny') 'VS Code の Local の実行環境のツール名（run_in_terminal、replace_string_in_file）でも止める' ($x.Out + $x2.Out)
    $x = Invoke-Script (Join-Path $pr 'tools/hooks/pre-tool-use.ps1') -StdIn (New-Payload 'powershell' @{ command = 'git status' } $pr) -WorkDir $pr
    Assert ($x.Out -notmatch 'deny') 'エージェントを指定しないチャットのシェルは、これまでどおり止めない' $x.Out
    Invoke-Git $pr add -A
    Invoke-Git $pr commit -q -m '[TASKS] テストのタスク' --no-verify
    Write-Utf8File $ptf ((Read-Utf8File $ptf) + "`n")
    $env:HARNESS_ORCHESTRATED = '1'
    $r = Invoke-Script (Join-Path $pr 'tools/save-step.ps1') @('-Project', 'P-DIR', '-Step', 'plan') -WorkDir $pr
    Remove-Item Env:HARNESS_ORCHESTRATED
    Assert ($r.Out -match 'まとめ役' -and -not (Test-Path (Join-Path $pr 'tasks/metrics/P-DIR-agents.csv'))) 'まとめ役から動いているときは、記録も commit もしない' $r.Out
    $r = Invoke-Script (Join-Path $pr 'tools/save-step.ps1') @('-Project', 'P-DIR', '-Step', 'plan') -WorkDir $pr
    $acsv = Read-Utf8File (Join-Path $pr 'tasks/metrics/P-DIR-agents.csv')
    Assert ($r.Code -eq 0 -and $acsv -match ',P-DIR,planner,plan,,,plan@[0-9a-f]{12},[^,]*,[0-9a-f]+,chat') 'チャットの依頼の最後に、依頼の版・モデル・ハーネスの版を記録する' ($r.Out + $acsv)
    Assert ((@(& git -C $pr log --format=%s -1) -join '') -eq '[TASKS] P-DIR のタスク分解（チャット）' -and @(& git -C $pr status --porcelain -- tasks).Count -eq 0) 'その工程の成果を決まった件名で commit する' ($r.Out + $r.Err)

    # 総点検：承認の抜け穴、古いレビュー結果、同時実行
    Invoke-Script (Join-Path $pr 'tools/approve-design.ps1') @('-Path', 'docs/design/P-DIR.html', '-All') -WorkDir $pr | Out-Null
    Write-Utf8File $pdp ((Read-Utf8File $pdp) -replace '</body>', "<section id=`"DD-003`" data-from=`"BD-001`">`n<h2>DD-003 あとから足した項目</h2>`n<p>あとから足す。</p>`n</section>`n`n</body>")
    $ap = Get-DesignApprovals $pdp
    Assert ($ap['DD-003'].Approval -eq '未承認' -and $ap['DD-002'].Approval -eq '承認済み') '全部を承認したあとで足した項目は、承認しないと未承認のまま' $ap['DD-003'].Approval
    Invoke-Git $pr checkout -- docs/design/P-DIR.html
    $legacyPath = Join-Path $pr 'docs/design/legacy.html'
    Write-Utf8File $legacyPath "<!DOCTYPE html>`n<html><head>`n<meta name=`"project`" content=`"P-OLD`">`n<meta name=`"status`" content=`"承認済み`">`n</head><body>`n<section id=`"BD-101`">`n<h2>BD-101 古い</h2>`n<p>a</p>`n</section>`n<section id=`"DD-101`" data-from=`"BD-101`">`n<h2>DD-101 古い1</h2>`n<p>b</p>`n</section>`n<section id=`"DD-102`" data-from=`"BD-101`">`n<h2>DD-102 古い2</h2>`n<p>c</p>`n</section>`n</body></html>`n"
    $r = Invoke-Script (Join-Path $pr 'tools/approve-design.ps1') @('-Path', 'docs/design/legacy.html', '-Items', 'DD-101', '-NoCommit') -WorkDir $pr
    $ap = Get-DesignApprovals $legacyPath
    Assert ($r.Out -match '項目ごとの承認に移します' -and $ap['DD-102'].Approval -eq '承認済み' -and $ap['DD-102'].ApprovedHash -and $ap['BD-101'].ApprovedHash) '設計書全体だけの承認から移すときは、承認済みだった項目もそのまま記録する' ($r.Out + $r.Err)
    Remove-Item $legacyPath
    # 要確認にしたとき、完了していないタスクの古いレビュー結果は消し、完了したタスクのものは残す
    Write-Utf8File $ptf ($taskHead + $t1 + ($t2 -replace 'T-002 呼び出し元', 'T-002 呼び出し元' -replace '- 状態: 未着手', '- 状態: 完了'))
    New-Item -ItemType Directory -Path (Join-Path $pr 'tasks/reviews') -Force | Out-Null
    foreach ($id in 'T-001', 'T-002') { Write-Utf8File (Join-Path $pr "tasks/reviews/$id.md") "---`ntask: $id`n判定: 合格`n---`n" }
    Invoke-Git $pr add -A
    Invoke-Git $pr commit -q -m '[TASKS] テストの準備' --no-verify
    Invoke-Script (Join-Path $pr 'tools/sync-design.ps1') @('-Path', 'tasks/P-DIR.md', '-Mark') -WorkDir $pr | Out-Null
    Write-Utf8File $pdp ((Read-Utf8File $pdp) -replace '(<h2>DD-001[^<]*</h2>)', "`$1`n<p>さらに変える。</p>" -replace '(<h2>DD-002[^<]*</h2>)', "`$1`n<p>こちらも変える。</p>")
    Invoke-Git $pr add -A
    Invoke-Git $pr commit -q -m '[DOCS] 設計を変える'
    $r = Invoke-Script (Join-Path $pr 'tools/sync-design.ps1') @('-Path', 'tasks/P-DIR.md', '-Mark') -WorkDir $pr
    Assert ((-not (Test-Path (Join-Path $pr 'tasks/reviews/T-001.md'))) -and (Test-Path (Join-Path $pr 'tasks/reviews/T-002.md'))) '要確認にしたとき、完了していないタスクの古いレビュー結果は消し、完了したタスクのものは残す' $r.Out
    # まとめ役の実行中は、二重の実行とチャットの commit を止める
    $me = Get-Process -Id $PID
    Write-Utf8File (Join-Path $pr '.harness/run-project.lock') (([pscustomobject]@{ pid = $PID; started = $me.StartTime.ToString('o'); time = 'test' }) | ConvertTo-Json)
    $r = Invoke-Script (Join-Path $pr 'tools/save-step.ps1') @('-Project', 'P-DIR', '-Step', 'plan') -WorkDir $pr
    Assert ($r.Code -eq 1 -and $r.Out -match 'まとめ役') 'まとめ役の実行中は、チャットの記録と commit を止める' $r.Out
    $r = Invoke-Script (Join-Path $pr 'tools/run-project.ps1') @('-Path', 'tasks/P-DIR.md') -WorkDir $pr
    Assert ($r.Code -eq 1 -and $r.Out -match 'すでに動いています') 'まとめ役を二重に動かさない' $r.Out
    $bad = @()
    foreach ($c in @(@('tools/approve-design.ps1', '-Path', 'docs/design/P-DIR.html', '-All'), @('tools/integrate-tasks.ps1', '-Path', 'tasks/P-DIR.md'), @('tools/check-complete.ps1', '-Path', 'tasks/P-DIR.md', '-Merge'))) {
        $x = Invoke-Script (Join-Path $pr $c[0]) @($c | Select-Object -Skip 1) -WorkDir $pr
        if (-not ($x.Code -eq 1 -and $x.Out -match 'まとめ役（/harness-run）が動いています')) { $bad += "$($c[0]): $($x.Out)" }
    }
    Assert ($bad.Count -eq 0) 'まとめ役の実行中は、人の依頼の承認・統合・merge を重ねない' ($bad -join ' / ')
    $x = Invoke-Script (Join-Path $pr 'tools/check-complete.ps1') @('-Path', 'tasks/P-DIR.md') -WorkDir $pr
    Assert ($x.Out -notmatch 'まとめ役（/harness-run）が動いています') 'まとめ役の実行中でも、完了確認の表示だけはできる' $x.Out
    Write-Utf8File (Join-Path $pr '.harness/run-project.lock') (([pscustomobject]@{ pid = 999999; started = 'x'; time = 'test' }) | ConvertTo-Json)
    Assert ($null -eq (Get-OrchestratorLock $pr)) '終わったまとめ役の印は無視する'
    Remove-Item (Join-Path $pr '.harness/run-project.lock')

    # ------------------------------------------------------------ 進行中のタスクに対する設計変更
    Write-Output 'active worktree design change'
    $approve = Join-Path $pr 'tools/approve-design.ps1'
    $sync = Join-Path $pr 'tools/sync-design.ps1'
    Invoke-Script $approve @('-Path', $pdp, '-All') -WorkDir $pr | Out-Null
    Invoke-Script $sync @('-Path', $ptf, '-Confirm', 'T-001,T-002') -WorkDir $pr | Out-Null
    $r = Invoke-Script (Join-Path $pr 'tools/schedule-tasks.ps1') @('-Path', $ptf, '-CreateWorktrees') -WorkDir $pr
    $active = Get-TaskWorktreePath $pr 'T-001'
    Assert ($r.Code -eq 0 -and [bool]$active) '設計変更の前にタスクの worktree を作れる' ($r.Out + $r.Err)

    $oldDesign = Read-Utf8File $pdp
    $newRef = "<section id=`"BD-002`">`n<h2>BD-002 設定エラーの扱い</h2>`n<p>設定エラーを通知する。</p>`n</section>`n"
    $withRef = $oldDesign -replace '</body>', "$newRef</body>"
    Write-Utf8File $pdp $withRef
    Invoke-Script $approve @('-Path', $pdp, '-Items', 'BD-002') -WorkDir $pr | Out-Null
    $approvedDesign = Read-Utf8File $pdp
    Write-Utf8File $pdp ($approvedDesign -replace '(<section id="DD-001"[^>]*data-from=")BD-001"', '${1}BD-002"')
    $approval = (Get-DesignApprovals $pdp)['DD-001']
    Assert ($approval.Approval -eq '変更あり' -and $approval.From -contains 'BD-002') '同じ本文でも参照元を変えると詳細設計は再承認が必要になる'
    Invoke-Git $pr add -- $pdp
    Invoke-Git $pr commit -qm '[DOCS] 設計の参照元を変更'
    Invoke-Script $sync @('-Path', $ptf, '-Mark') -WorkDir $pr | Out-Null
    Invoke-Script $approve @('-Path', $pdp, '-Items', 'DD-001') -WorkDir $pr | Out-Null
    $newAfter = '02_変更後/EC/src/config/new-scope.cpp'
    $newBefore = '01_変更前/EC/src/config/new-scope.cpp'
    Write-Utf8File (Join-Path $pr $newBefore) "void Example() {}"
    Write-Utf8File (Join-Path $pr $newAfter) "void Example() {}"
    $fileRow = [regex]'\| EC/src/config/loader\.cpp[^\r\n]*'
    Write-Utf8File $pfl ($fileRow.Replace((Read-Utf8File $pfl), ('$0' + "`n| EC/src/config/new-scope.cpp | 変更 | DD-001 | 設計変更 |"), 1))
    $taskFileLine = [regex]'  - 02_変更後/EC/src/config/loader\.cpp'
    $taskText = $taskFileLine.Replace((Read-Utf8File $ptf), ('$0' + "`n  - $newAfter"), 1)
    Write-Utf8File $ptf ($taskText -replace '\[ \] タイムアウトする', '[ ] 最新の受け入れ条件')
    Invoke-Git $pr add -- $newBefore $newAfter $pfl $ptf
    Invoke-Git $pr commit -qm '[TASKS] 設計に合わせてタスクを更新'
    $activeFile = Join-Path $active '02_変更後/EC/src/config/loader.cpp'
    Add-Content -LiteralPath $activeFile -Value '// 作業中' -Encoding UTF8
    $r = Invoke-Script $sync @('-Path', $ptf, '-Confirm', 'T-001') -WorkDir $pr
    Assert ($r.Code -eq 1 -and (Get-TaskList $ptf).Tasks[0].Status -eq '要確認' -and (Read-Utf8File $activeFile) -match '作業中' -and -not (Test-Path (Join-Path $active $newAfter))) '新しいコピーを取り込めない間は作業中の変更を保護して要確認に残す' $r.Out
    Invoke-Git $active commit -qam '[T-001] 作業中の変更を記録'
    $r = Invoke-Script $sync @('-Path', $ptf, '-Confirm', 'T-001') -WorkDir $pr
    $info = (Read-Utf8File (Join-Path $active '.harness/current-task.json')) | ConvertFrom-Json
    $liveTask = (Get-TaskList (Join-Path (Get-MainWorktreeRoot $active) $info.tasksFile)).Tasks[0]
    Assert ($r.Code -eq 0 -and $liveTask.Status -eq '実装中' -and $liveTask.Acceptance -contains '最新の受け入れ条件' -and $info.files -contains $newAfter -and (Test-Path (Join-Path $active $newBefore)) -and (Test-Path (Join-Path $active $newAfter)) -and (Read-Utf8File $activeFile) -match '作業中') '再確認で worktree の変更範囲とコピーが更新され、既存の作業を保持する' ($r.Out + $r.Err)

    # ------------------------------------------------------------ 実機での確認用の試し（samples/trial）
    Write-Output 'start-trial'
    $hcfg = (Read-Utf8File (Join-Path $hcopy '.harness/config.json')) | ConvertFrom-Json
    $hcfg | Add-Member -NotePropertyName agent -NotePropertyValue ([pscustomobject]@{ command = $psExe; args = @('-NoProfile', '-File', (Join-Path $here 'fixtures/fake-agent.ps1'), '{agent}', '{prompt}'); timeoutMinutes = 5; retryWaitSeconds = 0 }) -Force
    Write-Utf8File (Join-Path $hcopy '.harness/config.json') ($hcfg | ConvertTo-Json -Depth 5)
    $trialDir = Join-Path $tmp 'trial'
    $r = Invoke-Script (Join-Path $hcopy 'samples/trial/start-trial.ps1') @('-Dir', $trialDir, '-Run') -WorkDir $hcopy
    $tr = Join-Path $trialDir 'P-TRIAL'
    $trOut = $r.Out + $r.Err
    Assert ((Test-Path (Join-Path $tr '.git')) -and ((Get-DesignInfo (Join-Path $tr 'docs/design/P-TRIAL.html')).Status -eq '承認済み')) '試し用の案件のリポジトリと、承認済みの設計書ができる' $trOut
    $tcfg = (Read-Utf8File (Join-Path $tr '.harness/config.json')) | ConvertFrom-Json
    Assert ($tcfg.hookLog -eq $true -and ([string]$tcfg.systems.EC) -match 'trial/system/EC') '試し用のリポジトリだけで、既存システムを試し用のソースにし、hookLog を有効にする' $trOut
    Assert ((Read-Utf8File (Join-Path $hcopy '.harness/config.json')) -notmatch 'trial/system') 'ハーネスのリポジトリの設定は書き換えない'
    $tst = @{}; foreach ($t in (Get-TaskList (Join-Path $tr 'tasks/P-TRIAL.md')).Tasks) { $tst[$t.Id] = $t.Status }
    Assert ((Test-Path (Join-Path $tr '01_変更前/EC/src/config/loader.cpp')) -and $tst['T-001'] -eq '完了' -and $tst['T-002'] -eq '完了') '-Run で、試し用の設計書（DD-001・DD-002）から統合まで進む' $trOut
    Assert ($trOut -match '完了確認：未完了' -and $tst['T-003'] -eq '保留') '最後に完了確認の結果と、保留のタスクを表示する' $trOut

    # ------------------------------------------------------------ Git フック
    Write-Output 'git hooks'
    $msgFile = Join-Path $tmp 'msg.txt'
    $cm = Join-Path $tools 'githooks/commit-msg.ps1'
    Write-Utf8File $msgFile "設定を直した`n"
    $r = Invoke-Script $cm @('-MessageFile', $msgFile) -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match '件名の先頭') '件名にタスクIDがなければ注意を出す（止めない）' $r.Out
    Write-Utf8File $msgFile "[T-001] タイムアウトを追加`n"
    $r = Invoke-Script $cm @('-MessageFile', $msgFile) -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match 'Refs') 'タスクの commit に Refs がなければ注意を出す' $r.Out
    Write-Utf8File $msgFile "[T-001] タイムアウトを追加`n`nRefs: DD-001`n"
    $r = Invoke-Script $cm @('-MessageFile', $msgFile) -WorkDir $work
    Assert ($r.Code -eq 0) '正しい形式なら通す' $r.Out
    Write-Utf8File $msgFile "[TASKS] T-002 を実装中にする`n"
    $r = Invoke-Script $cm @('-MessageFile', $msgFile) -WorkDir $work
    Assert ($r.Code -eq 0) '[TASKS] の commit を通す' $r.Out
    Write-Utf8File (Join-Path $work 'knowledge/findings/F-0003.md') "x`n"
    Invoke-Git $work add knowledge/findings/F-0003.md
    Write-Utf8File $msgFile "[DOCS] 指摘を追加`n"
    $r = Invoke-Script $cm @('-MessageFile', $msgFile) -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match 'apply-knowledge') 'Knowledge-Apply なしのナレッジ本体の変更に注意を出す' $r.Out
    Write-Utf8File $msgFile "[KNOWLEDGE] ナレッジ取り込み KP-0003`n`nKnowledge-Apply: KP-0003`n"
    $r = Invoke-Script $cm @('-MessageFile', $msgFile) -WorkDir $work
    Assert ($r.Code -eq 0) 'Knowledge-Apply 付きなら通す' $r.Out
    Invoke-Git $work reset -q
    Remove-Item (Join-Path $work 'knowledge/findings/F-0003.md')
    Write-Utf8File (Join-Path $work 'knowledge/cases/.gitkeep') ''
    Invoke-Git $work add knowledge/cases/.gitkeep
    Write-Utf8File $msgFile "[HARNESS] 雛形を追加`n"
    $r = Invoke-Script $cm @('-MessageFile', $msgFile) -WorkDir $work
    Assert ($r.Code -eq 0) 'ナレッジの空の雛形（.gitkeep）の追加は通す' $r.Out
    Invoke-Git $work reset -q

    $pc = Join-Path $tools 'githooks/pre-commit.ps1'
    Add-Content -LiteralPath (Join-Path $work '02_変更後/EC/src/config/loader.cpp') -Value "void More(HANDLE h) { WaitForSingleObject(h, INFINITE); }" -Encoding UTF8
    Invoke-Git $work add 02_変更後/EC/src/config/loader.cpp
    $r = Invoke-Script $pc -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match 'L-001') 'ステージした新しい違反は注意を出す（止めない）' $r.Out
    $rule = Join-Path $work 'lint/rules/L-001.yaml'
    $originalRule = Read-Utf8File $rule
    Write-Utf8File $rule ($originalRule -replace 'severity: error', 'severity: warning')
    $r = Invoke-Script $pc -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -match 'L-001.*warning') 'warning のみでも Git フックで報告し、コミットを止めない' $r.Out
    Write-Utf8File $rule $originalRule
    Invoke-Git $work reset -q
    Invoke-Git $work checkout -- 02_変更後/EC/src/config/loader.cpp
    Write-Utf8File (Join-Path $work 'src/note.txt') "for client project`n"
    Invoke-Git $work add src/note.txt
    $r = Invoke-Script $pc -WorkDir $work
    Assert ($r.Code -eq 0 -and $r.Out -notmatch 'NGワード') 'commit 前のフックは注意だけで、commit を止めない（NGワードの仕組みはない）' $r.Out
    Invoke-Git $work reset -q
} finally {
    Invoke-Git $work worktree prune
    Remove-Item -Recurse -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
}

Write-Output ''
Write-Output "合格 $script:passed 件、失敗 $script:failed 件"
if ($script:failed -gt 0) { exit 1 }
exit 0
