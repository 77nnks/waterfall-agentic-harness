---
applyTo: "lint/**"
---

# lint/ のファイルのルール

- `lint/rules/` はハーネスが最初から持つルールです。案件で昇格させたルールは、汎用ナレッジ（`.harness/config.json` の `sharedKnowledge`）の `lint/rules/` と `lint/tests/` に追加します（人が承認したあと）
- ルールの形式は `templates/lint-rule.yaml`。`id`、`from`（元になった指摘ID）、`severity`、`lang`、`pattern`、`message`、`scope` を書く
- `pattern` は正規表現で、シングルクォートで囲む。1行ずつに当てるので、複数行にまたがる書き方はしない
- ルールを足したら、検出されるべきコード（`L-xxx_bad.*`）と検出されてはいけないコード（`L-xxx_good.*`）を `tests/` に置き、`tools/lint/test-rules.ps1` が通ることを確認する
- `scope` は、既存コードでの誤検知を避けるため、ふつうは `new-code-only` にする
- `static-analysis.json`（cppcheck の設定）、`change-marker.json`（修正コメントの書式）、`exclude.txt` は、案件の担当者が決める設定です。エージェントは変えないでください
