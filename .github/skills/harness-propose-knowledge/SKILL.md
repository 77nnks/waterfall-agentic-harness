---
name: harness-propose-knowledge
description: 案件MDやレビュー結果から指摘を1件ずつ候補にし、推奨（承認・統合・却下）と理由を付けて knowledge/inbox/ に提案ファイルを作る。ナレッジへの取り込みや、案件の振り返りを依頼されたときに使う。
user-invocable: false
context: fork
---

# ナレッジ取り込みの提案

ナレッジへの取り込みは承認制です。このSkillでは **提案ファイルを作るだけ** で、`knowledge/findings/` には書き込みません。人が判定したあと、反映スクリプトが取り込みます。

## 入力

- 案件MD（`knowledge/projects/<案件ID>.md`、`templates/project-findings.md` の形式）
- レビュー結果の「ナレッジ候補」
- 結合テスト項目（`tasks/<案件ID>-it.md`）のうち、備考に「人が追加」とある項目（AI が拾えなかった観点。次の案件で設計書に書かれていない観点の手がかりになる）

## 手順

1. 案件MDのときは、先に `pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint-findings.ps1 -Path knowledge/projects/<案件ID>.md` を実行する。エラーがあれば提案を作らず、記入者に直してもらうよう報告する
   入力から、指摘を1件ずつ取り出す
2. 各候補について、`harness-search-knowledge` Skill で既存の指摘と重複していないかを調べる
3. 次の基準で推奨を決め、理由を書く
4. `templates/knowledge-proposal.md` の形式で `knowledge/inbox/KP-<連番>.md` に保存する。新しい指摘として推奨する候補には、カテゴリ・対象・混入工程・発見工程・重大度・共有・内容・原因・対策・チェック観点をすべて書く

## 推奨の基準

| 観点 | 確認すること | 推奨 |
|---|---|---|
| 重複 | 既存の指摘とほぼ同じではないか | 統合（既存のIDを示す） |
| 汎用性 | 他の案件でも起こりうるか | 低ければ「客先固有」で承認するか、却下 |
| 具体性 | 原因が「確認不足」だけになっていないか。チェック観点がYes/Noで答えられるか | 不十分なら修正案を付ける |
| 機密 | 客先名、製品名、固有のコードが含まれていないか | 含まれていれば伏せ字の案を付ける |

推奨には必ず理由を書いてください。人は理由を読んで判定します。

## 昇格の提案

同じカテゴリの指摘が既に3件以上ある場合は、提案ファイルの最後に「昇格の提案」として次のどれかを書きます。

- チェック観点をレビュー観点（`harness-review-diff`）に追加する
- 常時ルール（`.github/instructions/`）に追加する
- Lintルール（`lint/rules/`）にする。この場合は検出テスト（bad/good）の案も付ける

## してはいけないこと

- `knowledge/findings/`、`knowledge/cases/` に書き込む
- 提案ファイルの「判定」欄を埋める（人が書く欄です）
- 汎用ナレッジの `rejected.md`（`.harness/config.json` の `sharedKnowledge` のフォルダ）に載っている却下済みの内容を、理由なく再提案する
