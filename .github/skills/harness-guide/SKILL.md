---
name: harness-guide
description: 案件の今の状況と次にすることを案内する。「次は何をすればいい？」「今どこまで進んでいる？」「ハーネスの使い方は？」「環境は大丈夫？」と聞かれたときに使う。
---

# ハーネスの案内

人がハーネスの使い方や、案件の進み具合を聞いたときに使います。ファイルは編集しません。

## 手順

1. 案件の状況を表示する
   ```sh
   pwsh -NoProfile -ExecutionPolicy Bypass -File tools/status.ps1
   ```
2. 環境について聞かれたとき、またはスクリプトがエラーになっているときは、環境を診断する
   ```sh
   pwsh -NoProfile -ExecutionPolicy Bypass -File tools/doctor.ps1
   ```
3. 結果をもとに、次の形で答える
   - 今の状況（案件ごとに1〜2行）
   - 次にすること（`status.ps1` の「次にすること」）と、そのための具体的なコマンドや依頼の仕方
   - 人の判断が必要なもの（設計の承認、完了確認、エスカレーション、保留）があれば、それを先に書く
4. 操作の詳しい説明が必要なときは、運用マニュアル（`docs/operation-manual.md`、導入先では `docs/harness/operation-manual.md`）の該当する章を示す

## 工程と使うもの（早見表）

人が判断するのは「設計の承認」と「完了確認」の2か所だけです。ほかのチェックは注意を出すだけで、作業を止めません。

| 工程 | 人がすること | エージェント・スクリプト |
|---|---|---|
| 準備（PCごと、ハーネスのリポジトリで） | `tools/init-shared-knowledge.ps1`、`tools/add-system.ps1 -Name <システム名> -Path <フォルダ>` | - |
| 案件の開始（ハーネスのリポジトリで） | `tools/new-project.ps1 -Id <案件ID> -Name <案件名> -Dir <作業フォルダ>` | 案件のリポジトリを作る |
| 設計 | 設計書HTMLを書く → `tools/check-design.ps1` | planner（design-check）で点検 |
| **設計の承認** | 点検の指摘に対応し、できた設計項目から `tools/approve-design.ps1 -Path <設計書> -Items DD-001,…`（全部なら `-All`）で承認する | - |
| まとめ役 | `tools/run-project.ps1 -Path tasks/<案件ID>.md` を実行する（保留を直したら `-Retry <タスクID>` を付けて再実行。設計項目を追加で承認したら、もう一度実行） | 承認済みの項目の影響調査・コピー・タスク分解・結合テスト項目・実装・レビュー・統合を自動で進める |
| チャットで1工程ずつ | 決まった依頼を順に使う：`/impact` → `/plan` → `/it` → `/start-wave` → 各 worktree で `/implement` → `/review` → `integrate-tasks.ps1`。設計が変わったら `/design-change`、迷ったら `/next` | 依頼の最後の `save-step.ps1` が記録と commit をする |
| **完了確認** | `tools/check-complete.ps1 -Report` で状況を確かめ、よければ `-Merge` で main に merge（静的解析は既存の仕組みで別に行う） | - |
| ナレッジ（後でまとめて） | 判定を記入し `tools/apply-knowledge.ps1 -Commit` | planner（propose-knowledge） |

## してはいけないこと

- 人がすること（設計の承認、まとめ役の実行、完了確認と merge、ナレッジの反映）を代わりに実行しない。コマンドを示すだけにする
