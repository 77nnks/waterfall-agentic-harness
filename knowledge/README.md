# knowledge

案件の指摘をまとめ、ナレッジとして取り込むための場所です。

1案件＝1リポジトリなので、承認した指摘と Lint ルールは、すべて **汎用ナレッジ**（案件のリポジトリの外。`.harness/config.json` の `sharedKnowledge`）に入れて、次の案件に引き継ぎます。案件のリポジトリに残るのは、案件MDと提案ファイルだけです。

| 場所 | 内容 | 書き込めるもの |
|---|---|---|
| `projects/` | 案件MD（1案件1ファイル、`P-xxxx.md`） | 人（エージェントが下書きしてもよい） |
| `inbox/` | エージェントからの取り込み提案（`KP-xxxx.md`） | planner、人 |
| `categories.md` | 指摘のカテゴリ一覧 | 人 |
| 汎用ナレッジの `findings/` | 承認した指摘（1件1ファイル、`G-xxxx.md`） | 反映スクリプトのみ |
| 汎用ナレッジの `lint/rules/`、`lint/tests/` | 昇格させた Lint ルールと検出テスト | 人（昇格の提案を承認したとき） |
| 汎用ナレッジの `rejected.md` | 却下した候補と理由 | 反映スクリプトのみ |
| 汎用ナレッジの `impact/` | 案件ごとの影響調査の記録と振り返り（`P-xxxx.md`） | `tools/record-impact.ps1`（完了確認の merge のとき） |
| 汎用ナレッジの `team/` | チームの担当範囲の地図（`scope.json`）と機能の索引（`features.md`） | planner が `inbox/` に下書き → 人が `tools/apply-team-profile.ps1` で反映 |

`findings/`・`cases/`・`rejected.md`（案件のリポジトリの中）は、以前の版で案件ごとに指摘をためていた場所です。残っている指摘（`F-xxxx`）も検索とタスクからの参照に使えます。

## 流れ

1. 案件の区切りで、案件MD（`templates/project-findings.md`）を `projects/` に書く。エージェントに下書きを作らせてもよい
2. `tools/lint-findings.ps1` で書き方をチェックする（編集するとフックでも自動で確認される）
3. `planner` に `propose-knowledge` を依頼し、`inbox/` に提案ファイルを作らせる
4. 人が提案ファイルの「判定」欄を記入する（案件の後でまとめてよい。作業を止めるゲートではない）
5. 人が反映スクリプトを実行し、承認されたものを汎用ナレッジに取り込む

```sh
pwsh -NoProfile -ExecutionPolicy Bypass -File tools/apply-knowledge.ps1 -Path knowledge/inbox/KP-0001.md -Commit
```

- 判定が1つでも空なら、反映スクリプトは何も変更せずに止まります
- 汎用ナレッジが設定されていなければ止まります。`tools/init-shared-knowledge.ps1 -Path <フォルダ>` で用意してください（今はローカルのフォルダ、将来は共有フォルダに置いたものを同じ方法で指定すれば移行できます）
- 汎用ナレッジのリポジトリと、案件のリポジトリ（提案ファイルの状態）の両方に commit します
- 提案の「共有」欄（汎用 / 客先固有）は、指摘の属性（`share:`）として残ります。客先固有の指摘も、同じ客先の次の案件で使えるように汎用ナレッジに入ります
- 検索は `tools/search-knowledge.ps1` で行います

## 指摘ファイルの形式

```markdown
---
id: G-0123
category: 例外・エラー処理
module: 設定管理
phase_injected: 実装
phase_found: 結合テスト
severity: 高
share: 汎用            # 汎用 / 客先固有
tags: [タイムアウト, 外部通信]
from: P-2026-07/KP-0001
---
## 内容
## 原因
## 対策
## チェック観点
```
