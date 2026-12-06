---
description: 過去の影響調査の記録から、チームの地図（担当範囲と機能の索引）を下書きする
agent: planner
---
工程: team-map

過去の影響調査の記録から、チームの地図の下書きを作ってください（案件 ${input:project:案件ID（例：P-2026-07）} のリポジトリで作業する）。

1. team-profile Skill の「チームの地図の下書き」の手順で、knowledge/inbox/team-scope-draft.json と knowledge/inbox/team-features-draft.md を書く
2. tools/save-step.ps1 -Project ${input:project} -Step team-map を実行し、下書きの場所と、根拠の弱かったものを報告する。反映（tools/apply-team-profile.ps1）は人が行う
