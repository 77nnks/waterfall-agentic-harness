---
name: harness-team-map
description: 【人の操作・ときどき】チームの地図（担当範囲と機能の索引）を下書きしてもらう
disable-model-invocation: true
---
この依頼は **planner** エージェントが行います。今のエージェントが planner でなければ、planner をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。任されたエージェントは人に質問しません（サブエージェントからの質問は人に届かないため）。人の判断や値が要るときは「人に聞くこと」としてまとめて返して終え、メインのエージェントが人に聞いてから、もう一度任せます。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か planner に切り替えて、もう一度 /harness-team-map を使ってください」と伝えます。

`<案件ID>` などの値は、依頼に書かれていればそれを使います。書かれていなければ、案件IDは tasks/ の案件（`*.md`）が1つならそれを、いくつかあれば人に聞きます。タスクIDは、タスクの worktree なら `.harness/current-task.json` のものを使います。ほかの値は、まとめて1回で人に聞きます。

工程: team-map

過去の影響調査の記録から、チームの地図の下書きを作ってください（案件 <案件ID> のリポジトリで作業する）。

1. harness-team-profile Skill の「チームの地図の下書き」の手順で、knowledge/inbox/team-scope-draft.json と knowledge/inbox/team-features-draft.md を書く
2. tools/save-step.ps1 -Project <案件ID> -Step team-map を実行し、下書きの場所と、根拠の弱かったものを報告する。反映（tools/apply-team-profile.ps1）は人が行う
