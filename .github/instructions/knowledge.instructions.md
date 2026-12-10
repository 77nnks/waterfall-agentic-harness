---
applyTo: "knowledge/**/*.md"
---

# knowledge/ のファイルのルール

承認した指摘は、すべて汎用ナレッジ（`.harness/config.json` の `sharedKnowledge`）に入ります。案件のリポジトリの `knowledge/` で書いてよいのは、次の2つだけです。

| 場所 | 中身 | 書く人 |
|---|---|---|
| `projects/<案件ID>.md` | 案件MD（指摘のまとめ） | 人（エージェントが下書きしてもよい） |
| `inbox/KP-xxxx.md` | 取り込みの提案 | planner |

`findings/`、`cases/`、`rejected.md`、汎用ナレッジには書き込まないでください（反映は、人が /harness-apply-knowledge で頼み、operator が行います）。

## 案件MD（`projects/<案件ID>.md`、テンプレートは `templates/project-findings.md`）

- カテゴリは `knowledge/categories.md` の中から選ぶ。ここにない言葉は使わない
- 混入工程と発見工程の両方を書く
- チェック観点は必須で、Yes/No で答えられる形にする
- 1つの指摘には1つの原因だけを書く。原因に「確認不足」「不注意」だけを書かず、なぜ漏れたかまで書く
- 共有は「汎用」か「客先固有」
- 客先名、製品名、担当者名、客先固有のコードをそのまま書かない（伏せ字にする）
- 書いたら `tools/lint-findings.ps1` でチェックする（フックでも自動で確認される）

## 取り込みの提案（`inbox/KP-xxxx.md`、テンプレートは `templates/knowledge-proposal.md`）

- 候補ごとに、推奨（承認 / 統合（G-xxxx） / 却下）と理由を書く
- 「判定」と「コメント」は人が書く。空のままにする
- 汎用ナレッジの `rejected.md` にある却下済みの内容を、理由なく再提案しない
- 同じ種類の指摘が繰り返されているときは、「昇格の提案」（チェック観点、instructions、Lint ルール）を書く
