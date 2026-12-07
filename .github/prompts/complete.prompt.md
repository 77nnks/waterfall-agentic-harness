---
description: 完了確認と、main への merge（人の判断）
agent: operator
---
操作: complete

案件 ${input:project:案件ID（例：P-2026-07）} の完了確認をします。merge は人の判断なので、必ず確認をとってから実行してください。

1. `tools/check-complete.ps1 -Path tasks/${input:project}.md -Report` を実行する
2. ○（満たしている）、×（未完了）、△（参考の注意）を短くまとめる。× があれば、何が残っているかと、使う依頼を添える
3. 「main に merge しますか？」と聞く。× が残っているときは、未完了のまま merge することになると伝える。静的解析は既存の仕組みで別に行う、と一言添える
4. 「はい」なら `tools/check-complete.ps1 -Path tasks/${input:project}.md -Report -Merge` を実行し、結果を伝える
5. 次は、後でまとめて `/knowledge`（ナレッジの提案）→ 判定を書いて `/apply-knowledge`、と案内する
