---
description: 設計の承認（設計項目ごと。人の判断）
agent: operator
---
操作: approve

案件 ${input:project:案件ID（例：P-2026-07）} の設計を承認します。承認は人の判断なので、必ず確認をとってから実行してください。

1. tasks/${input:project}.md の frontmatter の design にある設計書を、`tools/check-design.ps1 -Path <設計書>` で確かめる
2. 設計書の設計項目（section の id）ごとに、見出しと状態（承認済み / 変更あり / 未承認）を一覧で見せ、書き方の注意があれば添える
3. どれを承認するかを聞く（例：DD-001,DD-002、または「全部」）。点検（`/design-review`）の指摘に対応したものだけを承認するよう、一言添える
4. 答えた項目を見せて「承認しますか？」と聞き、「はい」なら `tools/approve-design.ps1 -Path <設計書> -Items <項目>`（全部なら `-All`）を実行する
5. 結果をまとめる。承認し直した項目に「要確認」のタスクがあれば、その旨を伝える。次は `/run`（まとめ役）で進める、と案内する
