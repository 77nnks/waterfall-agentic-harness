---
name: harness-knowledge
description: 【人の操作・案件の後】案件MDから、ナレッジの取り込みを提案してもらう
disable-model-invocation: true
---
この依頼は **planner** エージェントが行います。今のエージェントが planner でなければ、planner をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。任されたエージェントは人に質問しません（サブエージェントからの質問は人に届かないため）。人の判断や値が要るときは「人に聞くこと」としてまとめて返して終え、メインのエージェントが人に聞いてから、もう一度任せます。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か planner に切り替えて、もう一度 /harness-knowledge を使ってください」と伝えます。

`<案件ID>` などの値は、依頼に書かれていればそれを使います。書かれていなければ、案件IDは tasks/ の案件（`*.md`）が1つならそれを、いくつかあれば人に聞きます。タスクIDは、タスクの worktree なら `.harness/current-task.json` のものを使います。ほかの値は、まとめて1回で人に聞きます。

工程: knowledge

案件 <案件ID> のナレッジの取り込みを提案してください。

1. harness-propose-knowledge Skill の手順で、knowledge/projects/<案件ID>.md から提案を作り、knowledge/inbox/ に置く
2. tools/save-step.ps1 -Project <案件ID> -Step knowledge を実行し、提案の場所と候補の数を報告する。判定と反映（tools/apply-knowledge.ps1）は人が行う
