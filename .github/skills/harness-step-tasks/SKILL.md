---
name: harness-step-tasks
description: 【1工程ずつ】承認済みの設計項目をタスクに分解する（/harness-run なら自動）
disable-model-invocation: true
---
この依頼は **planner** エージェントが行います。今のエージェントが planner でなければ、planner をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。任されたエージェントは人に質問しません（サブエージェントからの質問は人に届かないため）。人の判断や値が要るときは「人に聞くこと」としてまとめて返して終え、メインのエージェントが人に聞いてから、もう一度任せます。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か planner に切り替えて、もう一度 /harness-step-tasks を使ってください」と伝えます。

`<案件ID>` などの値は、依頼に書かれていればそれを使います。書かれていなければ、案件IDは tasks/ の案件（`*.md`）が1つならそれを、いくつかあれば人に聞きます。タスクIDは、タスクの worktree なら `.harness/current-task.json` のものを使います。ほかの値は、まとめて1回で人に聞きます。

工程: plan

案件 <案件ID> の計画を作ってください。

1. tools/sync-design.ps1 -Path tasks/<案件ID>.md -Mark を実行する。「要確認」のタスクはこの依頼では触らない（design-change の依頼で見直す）
2. harness-task-breakdown Skill の手順で、承認済みの設計項目のうち、まだタスクがない項目をタスクにして tasks/<案件ID>.md に追記する
   - 修正するファイルは 02_変更後/<システム名>/<元の相対パス> で、tasks/<案件ID>-files.md に載っているものだけ。足りなければ一覧に追記して tools/copy-sources.ps1 -Path tasks/<案件ID>-files.md を実行する
   - 関係する過去の指摘（harness-search-knowledge Skill）のチェック観点は、受け入れ条件に書き込む
3. tools/check-tasks.ps1 -Path tasks/<案件ID>.md の注意を直す（直せないものは理由を報告する）
4. tools/sync-design.ps1 -Path tasks/<案件ID>.md -Mark を実行し、計画したときの設計の内容をタスクに記録する
5. tools/save-step.ps1 -Project <案件ID> -Step plan を実行する
