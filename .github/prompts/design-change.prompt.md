---
description: 承認後に変わった設計項目に合わせて、要確認のタスクと対象ファイルの一覧を見直す
agent: planner
---
工程: design-change

案件 ${input:project:案件ID（例：P-2026-07）} で、設計の変更を見直してください。

1. tools/sync-design.ps1 -Path tasks/${input:project}.md -Mark を実行し、変わった設計項目と「要確認」のタスクを確かめる。設計項目が「変更あり」（人がまだ承認し直していない）なら、そのタスクには手を付けず、承認し直しが必要なことを報告する
2. 承認し直された設計項目の変更点を、git log -p -- <設計書> で確かめる
3. 要確認のタスクごとに見直す
   - 対象ファイルが増えたら tasks/${input:project}-files.md に追記し、tools/copy-sources.ps1 -Path tasks/${input:project}-files.md を実行する
   - 完了していないタスクは、受け入れ条件・修正するファイルを直す
   - 完了したタスクにさらに修正が必要なら、元のタスクは直さず、変更への対応のタスクを新しく追加する（設計項目は同じID）
   - 変更の影響がないタスクは、そのままにする
   - 変わった設計項目の結合テスト項目（tasks/${input:project}-it.md）も、設計に合わせて直す
4. tools/check-tasks.ps1 -Path tasks/${input:project}.md と tools/check-it.ps1 -Path tasks/${input:project}-it.md の注意を直す（直せないものは理由を報告する）
5. 見直したタスクを tools/sync-design.ps1 -Path tasks/${input:project}.md -Confirm <タスクID,…> で元の状態に戻し、続けて -Mark で新しいタスクの設計の内容を記録する
6. tools/save-step.ps1 -Project ${input:project} -Step design-change を実行し、見直した内容を報告する
