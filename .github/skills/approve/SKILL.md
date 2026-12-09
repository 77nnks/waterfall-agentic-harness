---
name: approve
description: 【人の操作・ゲート1】設計の承認（設計項目ごと）
disable-model-invocation: true
metadata:
  agent: operator
---
この依頼は **operator** エージェントが行います。今のエージェントが operator でなければ、operator をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。

`<案件ID>` などの値は、依頼に書かれていればそれを使います。書かれていなければ、案件IDは tasks/ の案件（`*.md`）が1つならそれを、いくつかあれば人に聞きます。タスクIDは、タスクの worktree なら `.harness/current-task.json` のものを使います。ほかの値は、まとめて1回で人に聞きます。

操作: approve

案件 <案件ID> の設計を承認します。承認は人の判断なので、必ず確認をとってから実行してください。

1. tasks/<案件ID>.md の frontmatter の design にある設計書を、`tools/check-design.ps1 -Path <設計書>` で確かめる
2. 設計書の設計項目（section の id）ごとに、見出しと状態（承認済み / 変更あり / 未承認）を一覧で見せ、書き方の注意があれば添える
3. どれを承認するかを聞く（例：DD-001,DD-002、または「全部」）。点検（`/design-review`）の指摘に対応したものだけを承認するよう、一言添える
4. 答えた項目を見せて「承認しますか？」と聞き、「はい」なら `tools/approve-design.ps1 -Path <設計書> -Items <項目>`（全部なら `-All`）を実行する
5. 結果をまとめる。承認し直した項目に「要確認」のタスクがあれば、その旨を伝える。次は `/run`（まとめ役）で進める、と案内する
