---
description: 案件の状況と、次にすること（次に使う依頼）を表示する
agent: planner
---
工程: next

案件 ${input:project:案件ID（例：P-2026-07）} の状況を確かめてください。

1. tools/status.ps1 -Project ${input:project} を実行する
2. 結果をもとに、次にすることを1つだけ、使う依頼（/impact、/plan など）かコマンドの形で答える。何も変更しない
