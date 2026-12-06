<#
.SYNOPSIS
  汎用ナレッジのリポジトリを用意し、このPCの .harness/config.json にパスを書く。

.DESCRIPTION
  汎用ナレッジは、案件をまたいで使う指摘（G-xxxx）と Lint ルールを置くリポジトリ。
  submodule は使わず、PCごとの設定ファイルに書いたパスで参照する。
    - -Path のフォルダがなければ作り、Git リポジトリとして初期化する
    - 既にナレッジのリポジトリがあれば、そのまま使う（足りないフォルダ team/、impact/ などがあれば足して commit する）
    - .harness/config.json の sharedKnowledge にパスを書く

  今はローカルのフォルダに置き、将来は共有フォルダ（\\server\... など）に置いたものを
  同じ方法で指定すれば移行できる。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/init-shared-knowledge.ps1 -Path C:\dev\waterfall-knowledge
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Root
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }

$full = [System.IO.Path]::GetFullPath($Path)
if (Test-IsUnderPath $full $Root) { Write-Output 'エラー: 汎用ナレッジは、案件のリポジトリの外に置いてください。'; exit 1 }

if (-not (Test-Path -LiteralPath $full)) { New-Item -ItemType Directory -Path $full -Force | Out-Null }
$isRepo = Test-Path -LiteralPath (Join-Path $full '.git')
if (-not $isRepo) {
    & git -C $full init -q
    foreach ($d in @('findings', 'lint/rules', 'lint/tests', 'team', 'impact')) {
        New-Item -ItemType Directory -Path (Join-Path $full $d) -Force | Out-Null
        Write-Utf8File (Join-Path $full "$d/.gitkeep") ''
    }
    Write-Utf8File (Join-Path $full 'README.md') (@(
        '# 汎用ナレッジ'
        ''
        '案件をまたいで使う指摘と Lint ルールです。'
        ''
        '| フォルダ | 内容 |'
        '|---|---|'
        '| `findings/` | 指摘（G-xxxx.md）。案件で承認した指摘はすべてここに入る。案件の tools/apply-knowledge.ps1 だけが追加・更新する |'
        '| `rejected.md` | 却下したナレッジ候補（同じ提案を繰り返さないため） |'
        '| `lint/rules/` | Lint ルール（L-xxx.yaml）。案件で承認した昇格の提案はここに追加する |'
        '| `lint/tests/` | Lint ルールの検出テスト |'
        '| `team/scope.json` | チームの担当範囲の地図（自チーム・他チーム・対象外）。planner が下書きし、人が tools/apply-team-profile.ps1 で反映する |'
        '| `team/features.md` | 機能ごとの索引（機能と、入口になる関数・ファイル）。反映の方法は scope.json と同じ |'
        '| `impact/` | 案件ごとの影響調査の記録（P-xxxx.md）。完了確認で main に merge したときに tools/record-impact.ps1 が書く |'
        ''
        '各案件のリポジトリでは、.harness/config.json の sharedKnowledge にこのフォルダのパスを書いて参照します。'
    ) -join "`n")
    Write-Utf8File (Join-Path $full 'rejected.md') "# 却下したナレッジ候補`n`n| 提案 | 候補 | 内容 | 理由 | 日付 |`n|---|---|---|---|---|`n"
    & git -C $full add -A
    & git -C $full commit -q -m '[KNOWLEDGE] 汎用ナレッジを初期化'
    if ($LASTEXITCODE -ne 0) { Write-Output '注意: 最初の commit に失敗しました（git の user.name / user.email を設定してください）。' }
    Write-Output "汎用ナレッジのリポジトリを作りました：$full"
} else {
    Write-Output "既存の汎用ナレッジを使います：$full"
    # 古い版で作った汎用ナレッジに、新しい版のフォルダを足す
    $added = @()
    foreach ($d in @('findings', 'lint/rules', 'lint/tests', 'team', 'impact')) {
        if (-not (Test-Path -LiteralPath (Join-Path $full $d))) {
            New-Item -ItemType Directory -Path (Join-Path $full $d) -Force | Out-Null
            Write-Utf8File (Join-Path $full "$d/.gitkeep") ''
            $added += "$d/.gitkeep"
        }
    }
    if ($added.Count -gt 0) {
        & git -C $full add -- @($added) 2>&1 | Out-Null
        & git -C $full commit -q -m '[KNOWLEDGE] 新しい版のフォルダを足す' 2>&1 | Out-Null
        Write-Output ("足りないフォルダを足しました：{0}" -f (($added | ForEach-Object { $_ -replace '/\.gitkeep$', '' }) -join '、'))
    }
}

# .harness/config.json に書く
$cfgFile = Join-Path $Root '.harness/config.json'
$cfg = [ordered]@{}
if (Test-Path -LiteralPath $cfgFile) {
    $cur = (Read-Utf8File $cfgFile) | ConvertFrom-Json
    foreach ($p in $cur.PSObject.Properties) { $cfg[$p.Name] = $p.Value }
}
$cfg['sharedKnowledge'] = ($full -replace '\\', '/')
Write-Utf8File $cfgFile (([pscustomobject]$cfg) | ConvertTo-Json -Depth 4)
Write-Output ".harness/config.json に sharedKnowledge を書きました。"
exit 0
