# テスト用の Copilot CLI の代わり。run-project.ps1 から「エージェント名 プロンプト」で呼ばれる
#   planner     : プロンプトの内容（影響調査 / タスク分解 / 結合テスト項目）に応じてファイルを書く
#   implementer : 修正するファイルに1行足して commit する
#   reviewer    : T-001 は1回目だけ失敗（終了コード 3、何も書かない）→ やり直しで合格、T-002 は1回目だけ差し戻し、
#                 T-003 はいつも差し戻し（.harness/fake-pass-T-003 があれば合格）
param([string]$Agent, [string]$Prompt)
$ErrorActionPreference = 'Stop'
$enc = New-Object System.Text.UTF8Encoding($false)
function Write-Text { param($Path, $Text) $d = Split-Path -Parent $Path; if ($d -and -not (Test-Path $d)) { New-Item -ItemType Directory $d -Force | Out-Null }; [System.IO.File]::WriteAllText($Path, $Text, $enc) }
$root = (& git rev-parse --show-toplevel)
$pid_ = [regex]::Match($Prompt, 'P-[A-Za-z0-9-]+').Value -replace '-(files|it)$', ''
$design = "docs/design/$pid_.html"
# 設計書の詳細設計（DD-）をすべて拾い、タスクと結合テスト項目をそれに対応させる
$dds = 'DD-001'
$dp = Join-Path $root $design
if (Test-Path $dp) {
    $found = @([regex]::Matches([System.IO.File]::ReadAllText($dp, $enc), 'id="(DD-\d+)"') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    if ($found.Count -gt 0) { $dds = ($found -join ', ') }
}
switch ($Agent) {
    'planner' {
        if ($Prompt -match '影響調査') {
            Write-Text (Join-Path $root "tasks/$pid_-files.md") @"
---
project: $pid_
design: $design
---

# 対象ファイル

| ファイル | 種別 | 設計項目 | 理由 |
|---|---|---|---|
| EC/src/config/loader.cpp | 変更 | $dds | タイムアウト |
| EC/src/app/main.cpp | 変更 | DD-001 | 呼び出し元 |
| UI/src/View.cs | 追加 | DD-001 | 画面 |
"@
        } elseif ($Prompt -match 'タスク分解') {
            $tasks = "---`nproject: $pid_`ndesign: $design`n---`n`n# タスク一覧`n"
            $n = 0
            foreach ($f in @('02_変更後/EC/src/config/loader.cpp', '02_変更後/EC/src/app/main.cpp', '02_変更後/UI/src/View.cs')) {
                $n++
                $tasks += "`n## T-00$n 変更 $n`n- 状態: 未着手`n- 設計項目: $dds`n- 修正するファイル:`n  - $f`n- 依存タスク: なし`n- 受け入れ条件:`n  - [ ] 変更されている`n- 検証方法: cppcheck、Lint`n- 参照した過去指摘: 該当なし（理由: テスト）`n"
            }
            $tasks += "`n## 対応するタスクがない設計項目`nなし`n"
            Write-Text (Join-Path $root "tasks/$pid_.md") $tasks
        } elseif ($Prompt -match '結合テスト項目') {
            Write-Text (Join-Path $root "tasks/$pid_-it.md") "---`nproject: $pid_`ndesign: $design`nstatus: 作成済み`n---`n`n| ID | 設計項目 | 前提条件 | 手順 | 期待結果 | 参照した過去指摘 | 備考 |`n|---|---|---|---|---|---|---|`n| IT-001 | $dds | なし | 起動する | 動く |  |  |`n`n## 対応する項目がない設計項目`nなし`n"
        }
    }
    'implementer' {
        $info = [System.IO.File]::ReadAllText((Join-Path $root '.harness/current-task.json'), $enc) | ConvertFrom-Json
        $id = $info.taskId
        $file = Join-Path $root (@($info.files)[0])
        $old = $(if (Test-Path $file) { [System.IO.File]::ReadAllText($file, $enc) } else { '' })
        Write-Text $file ($old + "// $id の変更 $(Get-Date -Format 'HHmmssfff')`n")
        & git -C $root add -A | Out-Null
        & git -C $root commit -q -m "[$id] 変更" -m 'Refs: DD-001' | Out-Null
    }
    'reviewer' {
        $id = [regex]::Match($Prompt, 'T-\d+').Value
        $countFile = Join-Path $root ".harness/fake-review-$id.txt"
        $count = $(if (Test-Path $countFile) { [int](Get-Content $countFile) } else { 0 }) + 1
        Set-Content -Path $countFile -Value $count
        if ($id -eq 'T-001' -and $count -eq 1) { exit 3 }
        $verdict = '合格'
        if ($id -eq 'T-002' -and $count -eq 1) { $verdict = '差し戻し' }
        if ($id -eq 'T-003' -and -not (Test-Path (Join-Path $root '.harness/fake-pass-T-003'))) { $verdict = '差し戻し' }
        Write-Text (Join-Path $root "tasks/reviews/$id.md") "---`ntask: $id`n判定: $verdict`n---`n# レビュー結果`n"
    }
}
exit 0
