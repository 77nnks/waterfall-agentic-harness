<#
.SYNOPSIS
  ハーネスを動かす環境を診断し、足りないものと直し方を表示する。

.DESCRIPTION
  実環境での調整（チューニング）の最初に実行する。項目ごとに OK / 注意 / NG を表示する。
  どの結果でも作業は止めない（終了コードはいつも 0）。NG は、直すとハーネスが使いやすくなるもの。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/doctor.ps1
#>
param([string]$Root, [switch]$AsJson)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }

$results = New-Object System.Collections.ArrayList
function Add-Result { param([string]$Name, [string]$Level, [string]$Detail, [string]$Fix = '') [void]$results.Add([pscustomobject]@{ Name = $Name; Level = $Level; Detail = $Detail; Fix = $Fix }) }
function Test-Exe { param([string]$Name) return [bool](Get-Command $Name -ErrorAction SilentlyContinue) }

# PowerShell
$v = $PSVersionTable.PSVersion
if ($v.Major -ge 7) { Add-Result 'PowerShell' 'OK' "$v" }
else { Add-Result 'PowerShell' '注意' "$v（Windows PowerShell）" 'Copilot のフックは pwsh（PowerShell 7）で動きます。PowerShell 7 を入れてください' }

# Git
$gv = (& git --version 2>$null)
if ($gv) { Add-Result 'Git' 'OK' "$gv" } else { Add-Result 'Git' 'NG' '見つかりません' 'Git for Windows を入れてください' }
& git -C $Root rev-parse --is-inside-work-tree 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { Add-Result 'リポジトリ' 'NG' "$Root は Git リポジトリではありません" '対象のリポジトリで実行してください' }
elseif (-not (Test-HasCommit $Root)) { Add-Result 'Git の履歴' '注意' 'commit がまだありません（git init しただけ）' '案件を作るとき（/new-project）に、最初の commit を自動で作ります' }
else {
    $untracked = @(& git -C $Root ls-files --others --exclude-standard -- tools .github .githooks 2>$null)
    if ($untracked.Count -gt 0) { Add-Result 'Git の履歴' '注意' "commit されていないハーネスのファイルが $($untracked.Count) 件あります" 'タスクの worktree に入りません。/wave か /run のときに自動で commit します' }
    else { Add-Result 'Git の履歴' 'OK' ("merge 先：" + (Get-MainBranch $Root)) }
}

# Git のフック
$hp = (& git -C $Root config core.hooksPath 2>$null)
if ($hp -eq '.githooks') { Add-Result 'Git のフック' 'OK' 'core.hooksPath = .githooks' }
else { Add-Result 'Git のフック' 'NG' "core.hooksPath = $hp" '/setup を使ってください（Git のフックを有効にする）' }

# Copilot のフック
$hj = Join-Path $Root '.github/hooks/harness.json'
if (Test-Path -LiteralPath $hj) {
    try { $null = (Read-Utf8File $hj) | ConvertFrom-Json; Add-Result 'Copilot のフック' 'OK' '.github/hooks/harness.json' }
    catch { Add-Result 'Copilot のフック' 'NG' 'harness.json が JSON として読めません' '.github/hooks/harness.json を直してください' }
} else { Add-Result 'Copilot のフック' 'NG' '.github/hooks/harness.json がありません' 'ハーネスを入れ直してください（ハーネスのリポジトリで /update-harness）' }
if (-not (Test-Exe 'pwsh')) { Add-Result 'pwsh コマンド' 'NG' 'pwsh が PATH にありません' 'Copilot のフックは pwsh で呼び出されます。PowerShell 7 を入れて PATH を通してください' }

# エージェントのモデル
foreach ($a in @('planner', 'implementer', 'reviewer', 'operator')) {
    $f = Join-Path $Root ".github/agents/$a.agent.md"
    if (-not (Test-Path -LiteralPath $f)) { Add-Result "エージェント $a" 'NG' 'agent ファイルがありません' 'ハーネスを入れ直してください（ハーネスのリポジトリで /update-harness）'; continue }
    $m = (Read-Frontmatter (Read-Utf8File $f)).Meta['model']
    Add-Result "エージェント $a" '注意' ("model: " + (@($m) -join ', ')) 'VS Code で model の行を編集し、補完に出るモデルIDと一致するか確かめてください（docs の確認手順 A2）'
}

# 設定ファイル
$cfg = Get-HarnessConfig $Root
if ($cfg.hookLog -eq $true) { Add-Result 'フックの記録' '注意' 'hookLog が有効です' '確認が終わったら .harness/config.json の hookLog を消してください' }
$shared = $cfg.sharedKnowledge
if (-not $shared) { Add-Result '汎用ナレッジ' '注意' '設定されていません（汎用の指摘も案件のナレッジに登録されます）' '/setup で汎用ナレッジの置き場所を答えてください' }
else {
    $sd = Get-SharedKnowledgeDir $Root
    if (-not $sd) { Add-Result '汎用ナレッジ' 'NG' "フォルダがありません：$shared" '/setup で場所を確かめるか、作り直してください' }
    elseif (-not (Test-Path -LiteralPath (Join-Path $sd '.git'))) { Add-Result '汎用ナレッジ' 'NG' "Git リポジトリではありません：$sd" '/setup で同じ場所を答えると初期化されます' }
    else { Add-Result '汎用ナレッジ' 'OK' $sd }
}
$gi = Join-Path $Root '.gitignore'
if ((Test-Path -LiteralPath $gi) -and ((Read-Utf8File $gi) -match '(?m)^\.harness/')) { Add-Result '.gitignore' 'OK' '.harness/ が含まれています' }
else { Add-Result '.gitignore' 'NG' '.harness/ が含まれていません（PCごとの設定が commit されてしまう）' '/setup を使ってください（.gitignore に入れる）' }

# 既存システムのソースとエージェントの呼び出し（まとめ役）
$systems = Get-SystemRoots $Root
$inHarnessRepo = (Test-Path -LiteralPath (Join-Path $Root 'tests/run-tests.ps1')) -and (Test-Path -LiteralPath (Join-Path $Root 'samples/trial'))
if ($systems.Count -eq 0 -and $inHarnessRepo) { Add-Result '既存システムのソース' 'OK' '案件ごとに、/new-project の入力画面で指定します' }
elseif ($systems.Count -eq 0) { Add-Result '既存システムのソース' '注意' '登録されていません（影響調査とコピーができません）' '/systems で指定してください' }
foreach ($n in $systems.Keys) {
    if (Test-Path -LiteralPath $systems[$n] -PathType Container) { Add-Result "既存システム：$n" 'OK' $systems[$n] }
    else { Add-Result "既存システム：$n" 'NG' "フォルダがありません：$($systems[$n])" '/systems で登録し直してください' }
}
$cfgAll = Get-HarnessConfig $Root
$agentCmd = $(if ($cfgAll.agent -and $cfgAll.agent.command) { [string]$cfgAll.agent.command } else { 'copilot' })
if (Get-Command $agentCmd -ErrorAction SilentlyContinue) { Add-Result 'エージェントの呼び出し' 'OK' $agentCmd }
else { Add-Result 'エージェントの呼び出し' '注意' "$agentCmd が見つかりません（まとめ役 /run が使えません）" 'Copilot CLI を公式の手順で入れて、PATH を通してください' }
# Copilot CLI が信頼したフォルダ（~/.copilot/config.json の trusted_folders）。
#   タスクの worktree はリポジトリの隣（<リポジトリ>-worktrees）にできるので、親のフォルダごと信頼していないと、
#   worktree でフックやリポジトリの設定が読まれないおそれがある
if ($agentCmd -eq 'copilot') {
    $home2 = $(if ($env:COPILOT_HOME) { $env:COPILOT_HOME } else { Join-Path $HOME '.copilot' })
    $cc = Join-Path $home2 'config.json'
    $parent = Split-Path -Parent $Root
    $trusted = @()
    if (Test-Path -LiteralPath $cc) { try { $trusted = @(((Read-Utf8File $cc) | ConvertFrom-Json).trusted_folders) } catch { } }
    $ok = @($trusted | Where-Object { $_ -and (Test-IsUnderPath $parent ([string]$_)) }).Count -gt 0
    $isHarnessRepo = (Test-Path -LiteralPath (Join-Path $Root 'tests/run-tests.ps1')) -and (Test-Path -LiteralPath (Join-Path $Root 'samples/trial'))
    if ($isHarnessRepo) {
        # ハーネスのリポジトリでは、案件のリポジトリを置くフォルダが分からないので、信頼したフォルダを示すだけ
        $list = @($trusted | Where-Object { $_ }) -join '、'
        if ($list) { Add-Result 'Copilot CLI の信頼' 'OK' "信頼したフォルダ：$list（案件のリポジトリは、この下に作ると worktree も含めて信頼される）" }
        else { Add-Result 'Copilot CLI の信頼' '注意' '信頼したフォルダがありません' "まとめ役（/run）を使うなら、案件のリポジトリを置くフォルダ（例：C:\dev\projects）でターミナルを開いて copilot を起動し、「このフォルダを記憶する」を選んでください" }
    }
    elseif ($ok) { Add-Result 'Copilot CLI の信頼' 'OK' "$parent を信頼済み（worktree も含む）" }
    else { Add-Result 'Copilot CLI の信頼' '注意' "$parent が信頼したフォルダにありません" "まとめ役（/run）はタスクの worktree（$((Split-Path -Leaf $Root))-worktrees）でも動きます。$parent でターミナルを開いて copilot を起動し、「このフォルダを記憶する」を選んでください（$cc の trusted_folders に入る）" }
}

# 修正コメント
$cm = Join-Path $Root 'lint/change-marker.json'
if (Test-Path -LiteralPath $cm) {
    $cmc = (Read-Utf8File $cm) | ConvertFrom-Json
    if ($cmc.enabled -eq $true) {
        if ($cmc.note -match '仮') { Add-Result '修正コメントの書式' '注意' '仮の書式のままです' 'lint/change-marker.json の start / end / kinds / keepOldLines を現場の決まりに合わせてください' }
        else { Add-Result '修正コメントの書式' 'OK' ([string]$cmc.start) }
        $au = (Get-HarnessConfig $Root).author
        if ($au) { Add-Result '担当者の名前' 'OK' $au }
        else { Add-Result '担当者の名前' '注意' '修正コメントに入れる名前がありません' '/setup で担当者の名前を答えてください' }
    } else { Add-Result '修正コメントのチェック' 'OK' '無効（lint/change-marker.json の enabled が false）' }
}

# Lint ルール
$out = & (Join-Path $PSScriptRoot 'lint/test-rules.ps1') -Root $Root
if ($LASTEXITCODE -eq 0) { Add-Result 'Lint ルールの検出テスト' 'OK' (@($out)[-1]) }
else { Add-Result 'Lint ルールの検出テスト' 'NG' (@($out | Where-Object { $_ -match '^NG' }) -join ' / ') 'lint/rules と lint/tests を確認してください' }

$ng = @($results | Where-Object { $_.Level -eq 'NG' }).Count
$warn = @($results | Where-Object { $_.Level -eq '注意' }).Count
if ($AsJson) {
    [pscustomobject]@{ ok = ($ng -eq 0); ng = $ng; warnings = $warn; results = @($results) } | ConvertTo-Json -Depth 4
} else {
    foreach ($r in $results) {
        Write-Output ("[{0}] {1}：{2}" -f $r.Level, $r.Name, $r.Detail)
        if ($r.Level -ne 'OK' -and $r.Fix) { Write-Output "       → $($r.Fix)" }
    }
    Write-Output ("診断：NG {0} 件、注意 {1} 件" -f $ng, $warn)
}
exit 0
