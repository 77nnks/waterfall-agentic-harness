---
name: complete
description: 【人の操作・ゲート2】完了確認と、main への merge
disable-model-invocation: true
---
この依頼は **operator** エージェントが行います。今のエージェントが operator でなければ、operator をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か operator に切り替えて、もう一度 /complete を使ってください」と伝えます。

`<案件ID>` などの値は、依頼に書かれていればそれを使います。書かれていなければ、案件IDは tasks/ の案件（`*.md`）が1つならそれを、いくつかあれば人に聞きます。タスクIDは、タスクの worktree なら `.harness/current-task.json` のものを使います。ほかの値は、まとめて1回で人に聞きます。

操作: complete

案件 <案件ID> の完了確認をします。merge は人の判断なので、必ず確認をとってから実行してください。

1. `tools/check-complete.ps1 -Path tasks/<案件ID>.md -Report` を実行する
2. ○（満たしている）、×（未完了）、△（参考の注意）を短くまとめる。× があれば、何が残っているかと、使う依頼を添える
3. 「main に merge しますか？」と聞く。× が残っているときは、未完了のまま merge することになると伝える。静的解析は既存の仕組みで別に行う、と一言添える
4. 「はい」なら `tools/check-complete.ps1 -Path tasks/<案件ID>.md -Report -Merge` を実行し、結果を伝える
5. 次は、後でまとめて `/knowledge`（ナレッジの提案）→ 判定を書いて `/apply-knowledge`、と案内する
