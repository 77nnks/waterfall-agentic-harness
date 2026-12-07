---
description: レビューに合格したタスクを統合ブランチに取り込む（チャットで1工程ずつ進めるとき）
agent: operator
---
操作: integrate

案件 ${input:project:案件ID（例：P-2026-07）} の、レビューに合格したタスクを統合してください。

1. `tools/integrate-tasks.ps1 -Path tasks/${input:project}.md` を実行する
2. 取り込んだタスク、取り込めなかったタスクと理由、注意をまとめる
3. 次にすることを案内する（残りのタスクがあれば `/start-wave`、全部終わっていれば `/it` または `/complete`）
