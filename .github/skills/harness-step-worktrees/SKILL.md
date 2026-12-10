---
name: harness-step-worktrees
description: 【1工程ずつ】実行できるタスクの worktree を作り、実装を始める（/harness-run なら自動）
disable-model-invocation: true
---
この依頼は **planner** エージェントが行います。今のエージェントが planner でなければ、planner をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。任されたエージェントは人に質問しません（サブエージェントからの質問は人に届かないため）。人の判断や値が要るときは「人に聞くこと」としてまとめて返して終え、メインのエージェントが人に聞いてから、もう一度任せます。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か planner に切り替えて、もう一度 /harness-step-worktrees を使ってください」と伝えます。

`<案件ID>` などの値は、依頼に書かれていればそれを使います。書かれていなければ、案件IDは tasks/ の案件（`*.md`）が1つならそれを、いくつかあれば人に聞きます。タスクIDは、タスクの worktree なら `.harness/current-task.json` のものを使います。ほかの値は、まとめて1回で人に聞きます。

工程: wave

案件 <案件ID> で、実装を始めてください。

1. tools/check-tasks.ps1 -Path tasks/<案件ID>.md の注意を確かめ、あれば報告する（止まらずに進める）
2. tools/schedule-tasks.ps1 -Path tasks/<案件ID>.md -CreateWorktrees を実行する
3. 作った worktree のフォルダとタスクIDを一覧で報告する。人は、各フォルダを VS Code で開き、implementer に implement の依頼（/harness-step-implement）をする
