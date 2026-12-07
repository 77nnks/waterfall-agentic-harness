---
description: 承認済みの設計項目をタスクに分解する
agent: planner
---
工程: plan

案件 ${input:project:案件ID（例：P-2026-07）} の計画を作ってください。

1. tools/sync-design.ps1 -Path tasks/${input:project}.md -Mark を実行する。「要確認」のタスクはこの依頼では触らない（design-change の依頼で見直す）
2. task-breakdown Skill の手順で、承認済みの設計項目のうち、まだタスクがない項目をタスクにして tasks/${input:project}.md に追記する
   - 修正するファイルは 02_変更後/<システム名>/<元の相対パス> で、tasks/${input:project}-files.md に載っているものだけ。足りなければ一覧に追記して tools/copy-sources.ps1 -Path tasks/${input:project}-files.md を実行する
   - 関係する過去の指摘（search-knowledge Skill）のチェック観点は、受け入れ条件に書き込む
3. tools/check-tasks.ps1 -Path tasks/${input:project}.md の注意を直す（直せないものは理由を報告する）
4. tools/sync-design.ps1 -Path tasks/${input:project}.md -Mark を実行し、計画したときの設計の内容をタスクに記録する
5. tools/save-step.ps1 -Project ${input:project} -Step plan を実行する
