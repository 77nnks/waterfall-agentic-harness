# テスト用の Copilot CLI の代わり。run-project.ps1 から「エージェント名 プロンプト」で呼ばれる
#   planner     : 依頼の「工程:」（impact / plan / it / design-change）に応じてファイルを書く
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
# 設計書の承認済みの詳細設計（DD-）を拾い、タスクと結合テスト項目をそれに対応させる
$dds = 'DD-001'
$dp = Join-Path $root $design
if (Test-Path $dp) {
    Import-Module (Join-Path $root 'tools/lib/Harness.psm1') -Force
    $found = @((Get-DesignInfo $dp).Sections | Where-Object { $_.Id -match '^DD-' -and $_.Approval -eq '承認済み' } | ForEach-Object { $_.Id })
    if ($found.Count -gt 0) { $dds = ($found -join ', ') }
}
switch ($Agent) {
    'planner' {
        if ($Prompt -match '工程: impact') {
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
        } elseif ($Prompt -match '工程: plan') {
            $tasks = "---`nproject: $pid_`ndesign: $design`n---`n`n# タスク一覧`n"
            $n = 0
            foreach ($f in @('02_変更後/EC/src/config/loader.cpp', '02_変更後/EC/src/app/main.cpp', '02_変更後/UI/src/View.cs')) {
                $n++
                $tasks += "`n## T-00$n 変更 $n`n- 状態: 未着手`n- 設計項目: $dds`n- 修正するファイル:`n  - $f`n- 依存タスク: なし`n- 受け入れ条件:`n  - [ ] 変更されている`n- 検証方法: Lint`n- 参照した過去指摘: 該当なし（理由: テスト）`n"
            }
            $tasks += "`n## 対応するタスクがない設計項目`nなし`n"
            Write-Text (Join-Path $root "tasks/$pid_.md") $tasks
        } elseif ($Prompt -match '工程: design-change') {
            # 要確認のタスクを、そのまま見直し済みにする
            $tf = Join-Path $root "tasks/$pid_.md"
            $ids = @([regex]::Matches([System.IO.File]::ReadAllText($tf, $enc), '(?ms)^## (T-\d+)[^\n]*\n(?:(?!^## ).)*?- 状態: 要確認') | ForEach-Object { $_.Groups[1].Value })
            if ($ids.Count -gt 0) { & (Join-Path $root 'tools/sync-design.ps1') -Path $tf -Confirm ($ids -join ',') -NoCommit | Out-Null }
        } elseif ($Prompt -match '工程: it') {
            Write-Text (Join-Path $root "tasks/$pid_-it.md") "---`nproject: $pid_`ndesign: $design`nstatus: 作成済み`n---`n`n| ID | 設計項目 | 観点 | 前提条件 | 手順 | 期待結果 | 参照した過去指摘 | 備考 |`n|---|---|---|---|---|---|---|---|`n| IT-001 | $dds | 変化 | なし | 起動する | 動く |  |  |`n| IT-002 | $dds | 非影響 | なし | 既存の操作をする | 従来どおり動く |  |  |`n`n## 対応する項目がない設計項目`nなし`n"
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
        $commit = & git -C $root rev-parse --verify "refs/heads/task/$id"
        Write-Text (Join-Path $root "tasks/reviews/$id.md") "---`ntask: $id`ncommit: $commit`n判定: $verdict`n---`n# レビュー結果`n"
    }
}
exit 0
