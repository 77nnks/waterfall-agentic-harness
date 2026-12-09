---
name: apply-knowledge
description: 【人の操作・案件の後】判定したナレッジ提案とチームの地図を反映する
disable-model-invocation: true
---
この依頼は **operator** エージェントが行います。今のエージェントが operator でなければ、operator をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か operator に切り替えて、もう一度 /apply-knowledge を使ってください」と伝えます。

操作: apply-knowledge

人が判定したものを、汎用ナレッジに反映してください（案件のリポジトリで行う）。

1. knowledge/inbox/ を見て、次を一覧で見せる
   - ナレッジ提案（KP-*.md）：「判定」がすべて書かれているか、status
   - チームの地図の下書き（team-scope-draft.json、team-features-draft.md）があるか
2. 判定が空の提案があれば、反映できないので、どの提案のどの欄かを伝える
3. 反映するものを聞き、見せて「反映しますか？」と確かめる
4. 「はい」なら、提案ごとに `tools/apply-knowledge.ps1 -Path <提案> -Commit`、下書きごとに `tools/apply-team-profile.ps1 -Path <下書き>` を実行する
5. 反映したもの、昇格の提案で人の対応が必要なものをまとめる
