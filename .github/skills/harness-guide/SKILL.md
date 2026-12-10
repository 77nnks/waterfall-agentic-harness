---
name: harness-guide
description: 案件の今の状況と次にすることを案内する。「次は何をすればいい？」「今どこまで進んでいる？」「ハーネスの使い方は？」「環境は大丈夫？」と聞かれたときに使う。
user-invocable: false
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
   - 次にすること（`status.ps1` の「次にすること」）と、そのための Copilot Chat の依頼（`/harness-approve`、`/harness-run` など）
   - 人の判断が必要なもの（設計の承認、完了確認、エスカレーション、保留）があれば、それを先に書く
4. 操作の詳しい説明が必要なときは、運用マニュアル（`docs/operation-manual.md`、導入先では `docs/harness/operation-manual.md`）の該当する章を示す

人は PowerShell のコマンドを打ちません。答えの中でコマンドを示さず、チャットの依頼で案内します。

## 工程と使う依頼（早見表）

人が判断するのは「設計の承認」と「完了確認」の2か所だけです。ほかのチェックは注意を出すだけで、作業を止めません。操作の依頼は operator が決まったスクリプトで行います。

| 工程 | 人が使う依頼 | 裏で動くもの |
|---|---|---|
| 準備（PCごと、ハーネスのリポジトリで） | `/harness-setup` | `doctor.ps1`、`add-system.ps1`、`init-shared-knowledge.ps1` |
| 案件の開始（ハーネスのリポジトリで） | `/harness-new-project`（EC・UI のベースにする場所もここで答える） | `new-project.ps1 -Dir -System` |
| 既存システムの場所 | `/harness-systems` | `add-system.ps1` |
| 設計 | 設計書HTMLを書き、`/harness-design-review` | planner（harness-design-checklist） |
| **設計の承認** | `/harness-approve`（項目を選んで「はい」） | `approve-design.ps1` |
| まとめ役 | `/harness-run`（保留を直したら「T-xxx を続きから」。項目を追加で承認したら、もう一度） | `run-project.ps1`：承認済みの項目の影響調査・コピー・タスク分解・結合テスト項目・実装・レビュー・統合 |
| チャットで1工程ずつ | `/harness-step-impact` → `/harness-step-tasks` → `/harness-step-test-items` → `/harness-step-worktrees` → 各 worktree で `/harness-step-implement` → `/harness-step-review` → `/harness-step-integrate`。設計が変わったら `/harness-step-design-change`、迷ったら `/harness-start` | 依頼の最後の `save-step.ps1` が記録と commit をする |
| **完了確認** | `/harness-complete`（結果を見て「はい」で merge。静的解析は既存の仕組みで別に行う） | `check-complete.ps1 -Report -Merge` |
| ナレッジ（後でまとめて） | `/harness-knowledge` → 判定を記入 → `/harness-apply-knowledge` | planner（harness-propose-knowledge）、`apply-knowledge.ps1` |
| チームの地図 | `/harness-team-map` → 確かめて `/harness-apply-knowledge` | `apply-team-profile.ps1` |
| ハーネスの更新 | `/harness-update`（ハーネスのリポジトリで） | `install-harness.ps1 -Update` |

## してはいけないこと

- 人がすること（設計の承認、まとめ役の実行、完了確認と merge、ナレッジの反映）を、この Skill の中で実行しない。使う依頼を示すだけにする
