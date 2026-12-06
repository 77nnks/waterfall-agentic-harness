# AGENTS.md

このリポジトリで動くすべてのエージェントが守るルールです。

## 役割と担当

| エージェント | 担当 | してはいけないこと |
|---|---|---|
| planner | 設計の点検、タスク分解、結合テスト項目の作成、ナレッジ候補の作成 | `tasks/`、`knowledge/inbox/`、`knowledge/projects/` 以外の編集 |
| implementer | `tasks/` に定義された1タスクの実装 | タスクの「修正するファイル」にないファイルの編集 |
| reviewer | diffのレビューと、結果（`tasks/reviews/<タスクID>.md`）の記録 | レビュー結果以外の編集 |

編集できる範囲は、エージェントごとのフック（agentファイルの `hooks`）とリポジトリのフックで強制されます。

設計書は人が書きます。エージェントは設計書を書き換えず、点検結果を報告します。

## ファイルの置き場所

1案件＝1リポジトリです。既存システムのソースはリポジトリの外（`.harness/config.json` の `systems`）にあり、読むだけです。

| 場所 | 中身 | 編集 |
|---|---|---|
| `01_変更前/<システム名>/<元の相対パス>` | 既存システムからコピーした元のファイル | しない（フックで止める） |
| `02_変更後/<システム名>/<元の相対パス>` | 修正するファイル（コピーしたものを直す。新しいファイルもここに作る） | implementer がタスクの範囲で |
| `tasks/<案件ID>-files.md` | 対象ファイルの一覧（影響調査の結果） | planner |

Lint と静的解析は、`02_変更後` のうち `01_変更前` から変わった行だけを見ます。

## 依頼の形

人やまとめ役からの依頼は、工程ごとの決まった依頼（`.github/prompts/<工程>.prompt.md`）で来ます。チャットでは `/design-review`、`/impact`、`/plan`、`/it`、`/design-change`、`/start-wave`、`/implement`、`/review`、`/knowledge`、`/team-map`、`/next` で呼びます。まとめ役も同じ文面を使います。依頼に書かれた手順を、順番どおり、省かずに行い、最後の `tools/save-step.ps1` で記録と commit をします。

設計項目は項目ごとに人が承認します。承認済みの項目だけを、影響調査・タスク分解・実装の対象にします。承認後に中身が変わった項目のタスクは「要確認」になり、見直すまで進めません。

## 共通ルール

- mainブランチに直接commitしない。mainへのmergeは人が行う
- commitメッセージの件名の先頭に、次のどれかを付ける（Gitのcommit-msgフックで確認される）
  - `[T-001]`：タスクの実装。本文に `Refs: <設計項目ID>` を書く
  - `[KNOWLEDGE]`：ナレッジの取り込み（`tools/apply-knowledge.ps1 -Commit` が付ける）
  - `[TASKS]`：タスクの状態の変更（`schedule-tasks` / `integrate-tasks` / `set-task-status` が付ける）
  - `[HARNESS]`：ハーネス自体の変更
  - `[DOCS]`：ドキュメントの変更
- `knowledge/findings/`、`knowledge/cases/`、汎用ナレッジ（`.harness/config.json` の `sharedKnowledge`）に直接書き込まない。取り込みたい内容は `knowledge/inbox/` に提案する
- tasks ファイルの「状態」は手で変えない（スクリプトが書き換える）
- Lintの抑制コメントには、必ず理由を書く
- 分からないことは推測で埋めず、「不明点」として報告する
- 次の操作は人が行う。エージェントは実行しない
  - `tools/approve-design.ps1`（設計の承認）
  - `tools/apply-knowledge.ps1`（ナレッジの反映）
  - `tools/integrate-tasks.ps1`（統合）
  - `tools/check-complete.ps1 -Merge`（完了確認と main への merge）
  - `tools/run-project.ps1`（まとめ役。人が設計の承認の後に実行する）
- フックを無効にする操作（`--no-verify` など）をしない
- 外部への通信（Web へのアクセス、`curl`、`Invoke-WebRequest`、`git push` など）をしない。客先のソースを外に出さないため（フックで止められる）
- commit するのは implementer（自分のタスクの worktree で）とスクリプトだけ。planner と reviewer は git で直接 commit せず、依頼の最後の `tools/save-step.ps1` に任せる

## フックで止められる操作

次の操作は、`.github/hooks/harness.json` のフックで止められます。止められたら、理由を読んで指示に従ってください。

- 人だけが変更するファイル（`knowledge/findings/`、`knowledge/cases/`、`knowledge/rejected.md`、汎用ナレッジ、`docs/design/`、`01_変更前/`、既存システムのソース、完了確認の結果 `tasks/*-complete.md`、作られたチームの instructions `.github/instructions/team.instructions.md`、フック自体）の編集
- planner・reviewer が、それぞれの編集できる範囲の外を編集すること（planner はレビュー結果 `tasks/reviews/` も編集できない）
- タスクの worktree で、タスクの「修正するファイル」以外の編集
- ナレッジやチームの地図の反映、影響調査の記録、main への merge、まとめ役の実行、フックを無効にする操作

## 合格基準

単体テストはなく、ビルドもハーネスでは行いません。次の3つをすべて満たしたものを合格とします。

1. 静的解析（cppcheck）で、変更した行に警告がない（`tools/lint/run-static-analysis.ps1`）
2. 独自Lintで新しい違反がない
3. タスクの受け入れ条件と、レビュー観点をすべて満たす

案件のゴールは、すべてのタスクの実装完了と、独自Lint・cppcheck の結果の確認（`tools/check-complete.ps1`）までです。
