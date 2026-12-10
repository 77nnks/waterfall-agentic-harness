<#
.SYNOPSIS
  案件を始める：1案件＝1リポジトリで、案件のリポジトリと、統合ブランチ・ひな形を作る。

.DESCRIPTION
  -Dir を付けて、ハーネスのリポジトリで実行する（ふつうはこちら）：
    1. <Dir>/<案件ID> に新しいリポジトリを作る（main ブランチ）
    2. ハーネスを入れる（tools/install-harness.ps1）
    3. ハーネスのリポジトリの .harness/config.json（既存システムの場所の既定、汎用ナレッジ、エージェントの呼び出しなど）と
       コピーし、Git のフックを有効にする（tools/install-hooks.ps1）
       -System で、この案件で使う既存システムのベースの場所を指定する（既定の場所を案件ごとに置き換える）
       -ReplaceSystems を付けると、-System で指定したシステムだけにする（入力画面 new-project-dialog.ps1 から使う）
    4. 導入を commit し、新しいリポジトリで下の手順を行う
  -Dir を付けずに、案件のリポジトリで実行すると、そのリポジトリで下の手順だけを行う。

  今のブランチ（ふつうは main）から統合ブランチ release/<案件ID> を作って切り替え、
  テンプレートから次のファイルを作って commit する。
    docs/design/<案件ID>.html      設計書（status: 作成中）
    tasks/<案件ID>.md              タスク定義
    tasks/<案件ID>-it.md           結合テスト項目（status: 作成中）
    tasks/<案件ID>-files.md        対象ファイルの一覧（planner が影響調査で書く）
    01_変更前/、02_変更後/          既存システムからコピーしたファイルの置き場所（copy-sources.ps1 がコピーする）
    knowledge/projects/<案件ID>.md 案件MD（指摘の記録）

.EXAMPLE
  # ハーネスのリポジトリで実行し、C:\dev\projects\P-2026-07 に案件のリポジトリを作る
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/new-project.ps1 -Id P-2026-07 -Name 設定読み込みの改修 -Dir C:\dev\projects
.EXAMPLE
  # 案件ごとに、EC と UI のベースにする既存システムの場所を指定する（「名前=場所」をカンマで並べる。言語は既定のものを引き継ぐ。「|言語」で指定もできる）
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/new-project.ps1 -Id P-2026-07 -Name 設定読み込みの改修 -Dir C:\dev\projects `
    -System 'EC=C:\src\EC_v3.2,UI=D:\repos\product-ui_v3.2|csharp'
  案件の途中で変えるときは、案件のリポジトリの Copilot Chat で /harness-systems を使う。
  人はこのスクリプトを直接実行せず、Copilot Chat の /harness-new-project で頼む（operator が実行する）。
#>
param(
    [Parameter(Mandatory)][string]$Id,
    [Parameter(Mandatory)][string]$Name,
    [string]$Root,
    [string]$Dir,
    [string[]]$System = @(),
    [switch]$ReplaceSystems,
    [switch]$NoCommit
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }

if ($Id -notmatch '^P-[A-Za-z0-9][A-Za-z0-9-]*$') { Write-Output 'エラー: 案件IDは P- で始まる英数字とハイフンにしてください（例：P-2026-07）。'; exit 1 }
# -System 'EC=C:\src\EC' / 'UI=D:\repos\ui|csharp'（カンマ区切りで複数も可）
$systemSpecs = @()
foreach ($s in @($System | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
    $m = [regex]::Match($s, '^([A-Za-z0-9_-]+)=([^|]+)(?:\|(cpp|c|csharp|other))?$')
    if (-not $m.Success) { Write-Output "エラー: -System は「名前=場所」か「名前=場所|言語」で書いてください（$s）。"; exit 1 }
    $systemSpecs += [pscustomobject]@{ Name = $m.Groups[1].Value; Path = $m.Groups[2].Value.Trim(); Lang = $m.Groups[3].Value }
}
function Set-ProjectSystems {
    param([string]$RepoRoot)
    if ($ReplaceSystems -and $systemSpecs.Count -gt 0) {
        # 入力画面から：指定したシステムだけにする（コピーした設定に残っていた古い場所は使わない）
        $cf = Join-Path $RepoRoot '.harness/config.json'
        if (Test-Path -LiteralPath $cf) {
            $c = [ordered]@{}
            foreach ($p in ((Read-Utf8File $cf) | ConvertFrom-Json).PSObject.Properties) { $c[$p.Name] = $p.Value }
            $c['systems'] = [pscustomobject]@{}
            Write-Utf8File $cf (([pscustomobject]$c) | ConvertTo-Json -Depth 6)
        }
    }
    foreach ($sp in $systemSpecs) {
        $r = Set-SystemConfig -Root $RepoRoot -Name $sp.Name -Path $sp.Path -Lang $sp.Lang
        Write-Output ("この案件の既存システム：{0} = {1}{2}{3}" -f $r.Name, $r.Path, $(if ($r.Lang) { "（$($r.Lang)）" } else { '' }), $(if ($r.Exists) { '' } else { '　注意: フォルダがまだありません' }))
    }
    $list = Get-SystemList $RepoRoot
    if ($list.Count -eq 0) { Write-Output '注意: 既存システムの場所がありません。案件のリポジトリで /harness-systems を使って指定してください。' }
    elseif ($systemSpecs.Count -eq 0) {
        foreach ($x in $list) { Write-Output ("この案件の既存システム（既定のまま）：{0} = {1}{2}" -f $x.Name, $x.Path, $(if ($x.Lang) { "（$($x.Lang)）" } else { '' })) }
    }
}

# ---------------------------------------------------------------- 案件のリポジトリを作る（-Dir）
if ($Dir) {
    $harnessRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    $repoPath = [System.IO.Path]::GetFullPath((Join-Path $Dir $Id))
    if ((Test-Path -LiteralPath $repoPath) -and @(Get-ChildItem -LiteralPath $repoPath -Force).Count -gt 0) { Write-Output "エラー: $repoPath は既にあり、空ではありません。"; exit 1 }
    if (Test-IsUnderPath $repoPath $harnessRoot) { Write-Output 'エラー: ハーネスのリポジトリの外に作ってください。'; exit 1 }
    New-Item -ItemType Directory -Path $repoPath -Force | Out-Null
    & git -C $repoPath init -q 2>&1 | Out-Null
    & git -C $repoPath symbolic-ref HEAD refs/heads/main 2>&1 | Out-Null
    Write-Output "リポジトリを作りました：$repoPath"
    & (Join-Path $PSScriptRoot 'install-harness.ps1') -Target $repoPath | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Output 'エラー: ハーネスを入れられませんでした。'; exit 1 }
    foreach ($f in @('config.json')) {
        $src = Join-Path $harnessRoot ".harness/$f"
        if (Test-Path -LiteralPath $src) {
            New-Item -ItemType Directory -Path (Join-Path $repoPath '.harness') -Force | Out-Null
            Copy-Item -LiteralPath $src -Destination (Join-Path $repoPath ".harness/$f") -Force
            Write-Output "設定をコピーしました：.harness/$f"
        }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $harnessRoot '.harness/config.json')) -and $systemSpecs.Count -eq 0) {
        Write-Output '注意: ハーネスのリポジトリに .harness/config.json がありません。/harness-new-project で既存システムの場所を答えるか、案件のリポジトリで /harness-systems を使ってください。'
    }
    Set-ProjectSystems $repoPath
    Push-Location -LiteralPath $repoPath
    try { & (Join-Path $repoPath 'tools/install-hooks.ps1') | Out-Null } finally { Pop-Location }
    & (Join-Path $repoPath 'tools/build-team-instructions.ps1') -Root $repoPath | ForEach-Object { Write-Output "  $_" }
    & git -C $repoPath add -A 2>&1 | Out-Null
    & git -C $repoPath commit -q -m '[HARNESS] ハーネスを導入する' 2>&1 | ForEach-Object { Write-Output "  $_" }
    if ($LASTEXITCODE -ne 0) { Write-Output 'エラー: 導入の commit に失敗しました。'; exit 1 }
    & (Join-Path $repoPath 'tools/new-project.ps1') -Id $Id -Name $Name -Root $repoPath
    $code = $LASTEXITCODE
    Write-Output ''
    Write-Output "案件のリポジトリ：$repoPath（以降の作業は、このフォルダを VS Code で開いて行う）"
    exit $code
}
if ($systemSpecs.Count -gt 0) { Set-ProjectSystems $Root }
# git init しただけ、またはハーネスを commit していないリポジトリでは、先に記録する（タスクの worktree にハーネスが入るように）
$hc = Save-HarnessCommit $Root
if ($hc -eq 'エラー') { Write-Output 'エラー: ハーネスのファイルを commit できませんでした。'; exit 1 }
if ($hc) { Write-Output "注意: $hc" }
$release = Get-ReleaseBranch $Id
& git -C $Root show-ref --verify --quiet "refs/heads/$release"
if ($LASTEXITCODE -eq 0) { Write-Output "エラー: ブランチ $release は既にあります。"; exit 1 }
$dirty = @(& git -C $Root status --porcelain --untracked-files=no)
if ($dirty.Count -gt 0) { Write-Output 'エラー: commit していない変更があります。先に commit するか元に戻してください。'; exit 1 }

$files = [ordered]@{
    "docs/design/$Id.html"        = 'templates/design-doc.html'
    "tasks/$Id.md"                = 'templates/tasks.md'
    "tasks/$Id-it.md"             = 'templates/integration-test.md'
    "tasks/$Id-files.md"          = 'templates/target-files.md'
    "knowledge/projects/$Id.md"   = 'templates/project-findings.md'
}
foreach ($k in $files.Keys) {
    if (Test-Path -LiteralPath (Join-Path $Root $k)) { Write-Output "エラー: $k は既にあります。"; exit 1 }
}

& git -C $Root switch -q -c $release
if ($LASTEXITCODE -ne 0) { Write-Output "エラー: ブランチ $release を作れませんでした。"; exit 1 }

$designRel = "docs/design/$Id.html"
foreach ($k in $files.Keys) {
    $text = Read-Utf8File (Join-Path $Root $files[$k])
    $text = $text -replace 'P-XXXX-XX', $Id -replace '<案件名>', $Name -replace 'docs/design/<設計書>\.html', $designRel
    Write-Utf8File (Join-Path $Root $k) $text
    Write-Output "作成: $k"
}

$keep = @()
foreach ($d in @((Get-BeforeDir), (Get-AfterDir))) {
    $k = "$d/.gitkeep"
    if (-not (Test-Path -LiteralPath (Join-Path $Root $k))) { Write-Utf8File (Join-Path $Root $k) ''; $keep += $k }
}
if (-not $NoCommit) {
    & git -C $Root add -- @($files.Keys) @($keep)
    & git -C $Root commit -q -m "[DOCS] 案件 $Id（$Name）を開始する"
    if ($LASTEXITCODE -ne 0) { Write-Output 'commit に失敗しました。'; exit 1 }
}
Write-Output ''
Write-Output "統合ブランチ $release を作りました。次の手順（案件のリポジトリを VS Code で開き、Copilot Chat で頼む）："
Write-Output "  1. $designRel に設計を書き、/harness-design-review で点検を頼む"
Write-Output "  2. できた設計項目から /harness-approve で承認する（設計の承認）"
Write-Output "  3. /harness-run で、承認済みの項目の影響調査から統合までを自動で進める（1工程ずつなら /harness-step-impact → /harness-step-tasks → /harness-step-test-items → /harness-step-worktrees → /harness-step-implement → /harness-step-review → /harness-step-integrate）"
Write-Output "  4. /harness-complete で完了確認をし、main に merge する"
exit 0
