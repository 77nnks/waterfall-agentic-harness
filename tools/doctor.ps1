<#
.SYNOPSIS
  ハーネスを動かす環境を診断し、足りないものと直し方を表示する。

.DESCRIPTION
  実環境での調整（チューニング）の最初に実行する。項目ごとに OK / 注意 / NG を表示する。
  NG が1つでもあれば終了コード 1。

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

# Git のフック
$hp = (& git -C $Root config core.hooksPath 2>$null)
if ($hp -eq '.githooks') { Add-Result 'Git のフック' 'OK' 'core.hooksPath = .githooks' }
else { Add-Result 'Git のフック' 'NG' "core.hooksPath = $hp" 'tools/install-hooks.ps1 を実行してください' }

# Copilot のフック
$hj = Join-Path $Root '.github/hooks/harness.json'
if (Test-Path -LiteralPath $hj) {
    try { $null = (Read-Utf8File $hj) | ConvertFrom-Json; Add-Result 'Copilot のフック' 'OK' '.github/hooks/harness.json' }
    catch { Add-Result 'Copilot のフック' 'NG' 'harness.json が JSON として読めません' '.github/hooks/harness.json を直してください' }
} else { Add-Result 'Copilot のフック' 'NG' '.github/hooks/harness.json がありません' 'tools/install-harness.ps1 で入れ直してください' }
if (-not (Test-Exe 'pwsh')) { Add-Result 'pwsh コマンド' 'NG' 'pwsh が PATH にありません' 'Copilot のフックは pwsh で呼び出されます。PowerShell 7 を入れて PATH を通してください' }

# エージェントのモデル
foreach ($a in @('planner', 'implementer', 'reviewer')) {
    $f = Join-Path $Root ".github/agents/$a.agent.md"
    if (-not (Test-Path -LiteralPath $f)) { Add-Result "エージェント $a" 'NG' 'agent ファイルがありません' 'tools/install-harness.ps1 で入れ直してください'; continue }
    $m = (Read-Frontmatter (Read-Utf8File $f)).Meta['model']
    Add-Result "エージェント $a" '注意' ("model: " + (@($m) -join ', ')) 'VS Code で model の行を編集し、補完に出るモデルIDと一致するか確かめてください（docs の確認手順 A2）'
}

# 設定ファイル
$cfg = Get-HarnessConfig $Root
if ($cfg.hookLog -eq $true) { Add-Result 'フックの記録' '注意' 'hookLog が有効です' '確認が終わったら .harness/config.json の hookLog を消してください' }
$shared = $cfg.sharedKnowledge
if (-not $shared) { Add-Result '汎用ナレッジ' '注意' '設定されていません（汎用の指摘も案件のナレッジに登録されます）' 'tools/init-shared-knowledge.ps1 -Path <フォルダ> を実行してください' }
else {
    $sd = Get-SharedKnowledgeDir $Root
    if (-not $sd) { Add-Result '汎用ナレッジ' 'NG' "フォルダがありません：$shared" 'パスを確認するか、tools/init-shared-knowledge.ps1 で作り直してください' }
    elseif (-not (Test-Path -LiteralPath (Join-Path $sd '.git'))) { Add-Result '汎用ナレッジ' 'NG' "Git リポジトリではありません：$sd" 'tools/init-shared-knowledge.ps1 で初期化してください' }
    else { Add-Result '汎用ナレッジ' 'OK' $sd }
}
$gi = Join-Path $Root '.gitignore'
if ((Test-Path -LiteralPath $gi) -and ((Read-Utf8File $gi) -match '(?m)^\.harness/')) { Add-Result '.gitignore' 'OK' '.harness/ が含まれています' }
else { Add-Result '.gitignore' 'NG' '.harness/ が含まれていません（PCごとの設定が commit されてしまう）' 'tools/install-hooks.ps1 を実行してください' }

# 既存システムのソースとエージェントの呼び出し（まとめ役）
$systems = Get-SystemRoots $Root
if ($systems.Count -eq 0) { Add-Result '既存システムのソース' '注意' '登録されていません（影響調査とコピーができません）' 'tools/add-system.ps1 -Name <システム名> -Path <フォルダ> で登録してください' }
foreach ($n in $systems.Keys) {
    if (Test-Path -LiteralPath $systems[$n] -PathType Container) { Add-Result "既存システム：$n" 'OK' $systems[$n] }
    else { Add-Result "既存システム：$n" 'NG' "フォルダがありません：$($systems[$n])" 'tools/add-system.ps1 で登録し直してください' }
}
$cfgAll = Get-HarnessConfig $Root
$agentCmd = $(if ($cfgAll.agent -and $cfgAll.agent.command) { [string]$cfgAll.agent.command } else { 'copilot' })
if (Get-Command $agentCmd -ErrorAction SilentlyContinue) { Add-Result 'エージェントの呼び出し' 'OK' $agentCmd }
else { Add-Result 'エージェントの呼び出し' '注意' "$agentCmd が見つかりません（tools/run-project.ps1 が使えません）" 'Copilot CLI を公式の手順で入れて、PATH を通してください' }

# 修正コメント
$cm = Join-Path $Root 'lint/change-marker.json'
if (Test-Path -LiteralPath $cm) {
    $cmc = (Read-Utf8File $cm) | ConvertFrom-Json
    if ($cmc.enabled -eq $true) {
        if ($cmc.note -match '仮') { Add-Result '修正コメントの書式' '注意' '仮の書式のままです' 'lint/change-marker.json の start / end / kinds / keepOldLines を現場の決まりに合わせてください' }
        else { Add-Result '修正コメントの書式' 'OK' ([string]$cmc.start) }
        $au = (Get-HarnessConfig $Root).author
        if ($au) { Add-Result '担当者の名前' 'OK' $au }
        else { Add-Result '担当者の名前' '注意' '修正コメントに入れる名前がありません' 'tools/set-author.ps1 -Name <名前> で書いてください' }
    } else { Add-Result '修正コメントのチェック' 'OK' '無効（lint/change-marker.json の enabled が false）' }
}

# 静的解析
$sa = Join-Path $Root 'lint/static-analysis.json'
if (Test-Path -LiteralPath $sa) {
    $c = (Read-Utf8File $sa) | ConvertFrom-Json
    foreach ($t in @($c.tools | Where-Object { $_.enabled -ne $false })) {
        $exe = ([regex]::Match($t.command, '^\s*"?([^"\s]+)')).Groups[1].Value
        if (Test-Exe $exe) { Add-Result "静的解析：$($t.name)" 'OK' $exe }
        elseif ($t.required) { Add-Result "静的解析：$($t.name)" 'NG' "$exe が見つかりません（チェックが不合格になります）" "$exe を入れて PATH を通してください" }
        else { Add-Result "静的解析：$($t.name)" '注意' "$exe が見つかりません（実行時は飛ばされます）" "$exe を入れて PATH を通してください" }
    }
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
if ($ng -gt 0) { exit 1 }
exit 0
