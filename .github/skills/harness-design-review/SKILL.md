---
name: harness-design-review
description: 【人の操作】設計書を点検してもらう（設計の承認の前）
disable-model-invocation: true
---
この依頼は **planner** エージェントが行います。今のエージェントが planner でなければ、planner をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。任されたエージェントは人に質問しません（サブエージェントからの質問は人に届かないため）。人の判断や値が要るときは「人に聞くこと」としてまとめて返して終え、メインのエージェントが人に聞いてから、もう一度任せます。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か planner に切り替えて、もう一度 /harness-design-review を使ってください」と伝えます。

`<案件ID>` などの値は、依頼に書かれていればそれを使います。書かれていなければ、案件IDは tasks/ の案件（`*.md`）が1つならそれを、いくつかあれば人に聞きます。タスクIDは、タスクの worktree なら `.harness/current-task.json` のものを使います。ほかの値は、まとめて1回で人に聞きます。

工程: design-review

案件 <案件ID> の設計書を点検してください。

1. tasks/<案件ID>.md の frontmatter の design にある設計書を、harness-design-checklist Skill の手順で点検する（過去の指摘も harness-search-knowledge Skill で検索する）
2. tools/check-design.ps1 -Path <設計書> の結果も合わせて、指摘を一覧で報告する（設計書は書き換えない）
3. 点検の結果は報告するだけで、記録や commit はしない
