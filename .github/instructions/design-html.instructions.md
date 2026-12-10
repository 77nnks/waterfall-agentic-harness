---
applyTo: "docs/design/**/*.html"
---

# 設計書（HTML）のルール

設計書は人が書きます。エージェントは設計書を編集せず、点検結果を報告してください。

設計書は次のルールで書かれています。点検のときに、ルール違反も報告してください。

- 見出し・段落・表などの構造タグだけを使う。装飾はCSS（別ファイル）に分ける
- 設計項目ごとに `<section id="...">` を付ける。IDは基本設計が `BD-xxx`、詳細設計が `DD-xxx`
- 1行に1要素を書く（Gitの差分を見やすくするため）
- 詳細設計の各項目は、元になった基本設計の項目を `data-from="BD-xxx"` で示す
- 見出しは「ID 名前」で始める（例：`<h2>DD-001 設定読み込みのタイムアウト</h2>`）
- `<meta name="project">` に案件ID、`<meta name="status">` に「作成中」を書く。承認は設計項目ごとに人が `/harness-approve` で行う（裏は `tools/approve-design.ps1`）（section に `data-status` と `data-approved` が入る。手で書かない）
- 承認したあとで項目の中身を変えると、その項目のタスクは「要確認」になる。人が確かめて承認し直す
- 書き方は `tools/check-design.ps1` でチェックできる

テンプレートは `templates/design-doc.html` にあります。
