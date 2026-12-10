---
name: harness-step-design-change
description: 【1工程ずつ】変わった設計項目に合わせてタスクを見直す（/harness-run なら自動）
disable-model-invocation: true
---
この依頼は **planner** エージェントが行います。今のエージェントが planner でなければ、planner をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。任されたエージェントは人に質問しません（サブエージェントからの質問は人に届かないため）。人の判断や値が要るときは「人に聞くこと」としてまとめて返して終え、メインのエージェントが人に聞いてから、もう一度任せます。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か planner に切り替えて、もう一度 /harness-step-design-change を使ってください」と伝えます。

`<案件ID>` などの値は、依頼に書かれていればそれを使います。書かれていなければ、案件IDは tasks/ の案件（`*.md`）が1つならそれを、いくつかあれば人に聞きます。タスクIDは、タスクの worktree なら `.harness/current-task.json` のものを使います。ほかの値は、まとめて1回で人に聞きます。

工程: design-change

案件 <案件ID> で、設計の変更を見直してください。

1. tools/sync-design.ps1 -Path tasks/<案件ID>.md -Mark を実行し、変わった設計項目と「要確認」のタスクを確かめる。設計項目が「変更あり」（人がまだ承認し直していない）なら、そのタスクには手を付けず、承認し直しが必要なことを報告する
2. 承認し直された設計項目の変更点を、git log -p -- <設計書> で確かめる
3. 要確認のタスクごとに見直す
   - 対象ファイルが増えたら tasks/<案件ID>-files.md に追記し、tools/copy-sources.ps1 -Path tasks/<案件ID>-files.md を実行する
   - 完了していないタスクは、受け入れ条件・修正するファイルを直す
   - 完了したタスクにさらに修正が必要なら、元のタスクは直さず、変更への対応のタスクを新しく追加する（設計項目は同じID）
   - 変更の影響がないタスクは、そのままにする
   - 変わった設計項目の結合テスト項目（tasks/<案件ID>-it.md）も、設計に合わせて直す
4. tools/check-tasks.ps1 -Path tasks/<案件ID>.md と tools/check-it.ps1 -Path tasks/<案件ID>-it.md の注意を直す（直せないものは理由を報告する）
5. 見直したタスクを tools/sync-design.ps1 -Path tasks/<案件ID>.md -Confirm <タスクID,…> で元の状態に戻し、続けて -Mark で新しいタスクの設計の内容を記録する
6. tools/save-step.ps1 -Project <案件ID> -Step design-change を実行し、見直した内容を報告する
