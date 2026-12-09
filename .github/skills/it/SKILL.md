---
name: it
description: 【1工程ずつ】結合テスト項目を作る（/run なら自動）
disable-model-invocation: true
---
この依頼は **planner** エージェントが行います。今のエージェントが planner でなければ、planner をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。任されたエージェントは人に質問しません（サブエージェントからの質問は人に届かないため）。人の判断や値が要るときは「人に聞くこと」としてまとめて返して終え、メインのエージェントが人に聞いてから、もう一度任せます。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か planner に切り替えて、もう一度 /it を使ってください」と伝えます。

`<案件ID>` などの値は、依頼に書かれていればそれを使います。書かれていなければ、案件IDは tasks/ の案件（`*.md`）が1つならそれを、いくつかあれば人に聞きます。タスクIDは、タスクの worktree なら `.harness/current-task.json` のものを使います。ほかの値は、まとめて1回で人に聞きます。

工程: it

案件 <案件ID> の結合テストの項目を作ってください。

1. task-breakdown Skill の「結合テスト項目」の手順で、承認済みの詳細設計のうち、tasks/<案件ID>-it.md にまだ項目がないものの項目を追記する（形式は templates/integration-test.md）
2. tools/check-it.ps1 -Path tasks/<案件ID>-it.md がエラーなしで通ったら、frontmatter の status を「作成済み」にする
3. tools/save-step.ps1 -Project <案件ID> -Step it を実行する
