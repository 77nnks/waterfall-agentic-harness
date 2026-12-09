---
name: update-harness
description: 【人の操作・ときどき】案件のリポジトリのハーネスを新しい版に更新する
disable-model-invocation: true
---
この依頼は **operator** エージェントが行います。今のエージェントが operator でなければ、operator をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か operator に切り替えて、もう一度 /update-harness を使ってください」と伝えます。

更新する案件のリポジトリのフォルダ（例：C:\dev\projects\P-2026-07）が依頼に書かれていなければ、人に聞きます。

操作: update-harness

案件のリポジトリのハーネスを、このハーネスのリポジトリの版に更新してください。ハーネスのリポジトリで行います。

- 更新する案件のリポジトリ：<案件のリポジトリのフォルダ>

1. `tools/install-harness.ps1 -Target <案件のリポジトリ> -Update` を実行する
2. 更新したもの、案件で書き換えていたので残したもの（lint/change-marker.json など）をまとめる
3. 案件のリポジトリを VS Code で開き直し、`/start` で状況を確かめるよう案内する
