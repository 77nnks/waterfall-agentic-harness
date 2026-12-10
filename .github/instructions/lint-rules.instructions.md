---
applyTo: "lint/**"
---

# lint/ のファイルのルール

- `lint/rules/` はハーネスが最初から持つルールです。案件で昇格させたルールは、汎用ナレッジ（`.harness/config.json` の `sharedKnowledge`）の `lint/rules/` と `lint/tests/` に追加します（人が承認したあと）
- ルールの形式は `templates/lint-rule.yaml`。`id`、`from`（元になった指摘ID）、`severity`、`lang`、`pattern`、`message`、`scope` を書く
- `pattern` は正規表現で、シングルクォートで囲む。1行ずつに当てるので、複数行にまたがる書き方はしない
- ルールを足したら、検出されるべきコード（`L-xxx_bad.*`）と検出されてはいけないコード（`L-xxx_good.*`）を `tests/` に置き、`tools/lint/test-rules.ps1` が通ることを確認する
- `scope` は、既存コードでの誤検知を避けるため、ふつうは `new-code-only` にする
- `exclude.txt` は、案件の担当者が決める設定です。エージェントは変えないでください
- 修正コメントの形（識別子）も、決まっていれば独自Lintのルールにできる。たとえば「`// [ADD]` などの識別子の形が違う」を検出する1行の正規表現にする（START〜END で囲まれているかのような、複数行にまたがる確認はしない）
