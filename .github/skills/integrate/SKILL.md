---
name: integrate
description: 【1工程ずつ】レビューに合格したタスクを統合ブランチに取り込む（/run なら自動）
disable-model-invocation: true
---
この依頼は **operator** エージェントが行います。今のエージェントが operator でなければ、operator をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か operator に切り替えて、もう一度 /integrate を使ってください」と伝えます。

`<案件ID>` などの値は、依頼に書かれていればそれを使います。書かれていなければ、案件IDは tasks/ の案件（`*.md`）が1つならそれを、いくつかあれば人に聞きます。タスクIDは、タスクの worktree なら `.harness/current-task.json` のものを使います。ほかの値は、まとめて1回で人に聞きます。

操作: integrate

案件 <案件ID> の、レビューに合格したタスクを統合してください。

1. `tools/integrate-tasks.ps1 -Path tasks/<案件ID>.md` を実行する
2. 取り込んだタスク、取り込めなかったタスクと理由、注意をまとめる
3. 次にすることを案内する（残りのタスクがあれば `/wave`、全部終わっていれば `/complete`）
