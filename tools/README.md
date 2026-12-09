# tools

ハーネスの裏で動くスクリプトです。**人は直接実行しません。** 人は VS Code の Copilot Chat で決まった依頼（`/start`、`/setup`、`/new-project`、`/approve`、`/run`、`/complete` など。スキル `.github/skills/<依頼>/`）を使い、操作役（`operator` エージェント）や各エージェントが、ここのスクリプトを決まった引数で実行します。下の表の「実行するもの」の「operator」は、人が依頼で頼んだときだけ実行するものです（承認と merge は、中身を見せて人の「はい」を待つ）。

| 人が使う依頼 | 裏で動くスクリプト |
|---|---|
| `/setup` | `doctor.ps1`、`setup-dialog.ps1`（入力画面。中で `add-system`・`init-shared-knowledge`・`set-author`・`install-hooks` と同じ保存をする） |
| `/new-project` | `new-project-dialog.ps1`（入力画面。中で `new-project.ps1 -Dir -System -ReplaceSystems`） |
| `/systems` | `add-system.ps1` |
| `/approve` | `check-design.ps1`、`approve-design.ps1` |
| `/run` | `run-project.ps1`（`-Retry`） |
| `/integrate` | `integrate-tasks.ps1` |
| `/complete` | `check-complete.ps1 -Report`（`-Merge`） |
| `/apply-knowledge` | `apply-knowledge.ps1 -Commit`、`apply-team-profile.ps1` |
| `/update-harness` | `install-harness.ps1 -Update` |
| `/start` | `doctor.ps1`、`status.ps1`（見るだけ） |

以下は、ハーネスを直す人向けの説明です。すべて PowerShell で、正式な実行環境は **PowerShell 7（`pwsh`）** です。すべて PowerShell で、正式な実行環境は **PowerShell 7（`pwsh`）** です。Windows 標準の PowerShell 5.1 でも動く書き方にしています（Git のフックは、PowerShell 7 がないPCでは 5.1 で動くため）。

エージェントは、実行ポリシーに左右されないように次の形で呼び出します。

```sh
pwsh -NoProfile -ExecutionPolicy Bypass -File tools/<スクリプト>.ps1 <引数>
```

| スクリプト | 用途 | 実行するもの |
|---|---|---|
| `install-harness.ps1` | ハーネスを対象のリポジトリにコピーする。`-Update` で新しい版に更新（案件で書き換えるファイルは残す） | operator（人の依頼で。ハーネスのリポジトリ） |
| `doctor.ps1` | 環境（PowerShell、Git、フック、モデルID、設定ファイル）を診断し、直し方を表示する（何があっても止めない） | operator（人の依頼で） |
| `new-project.ps1` | 案件を始める。`-Dir` を付けてハーネスのリポジトリで実行すると、案件のリポジトリを作ってハーネスと設定（`.harness/config.json`）を入れ、フックを有効にする。統合ブランチ `release/<案件ID>`、ひな形、`01_変更前`・`02_変更後` を作る。`-System 'EC=<場所>,UI=<場所>'` で、この案件でベースにする既存システムの場所を指定する | operator（人の依頼で） |
| `add-system.ps1` | 既存システムの場所と言語（`-Lang cpp / csharp` など）を設定ファイルに書く（設定ファイルを直接書いてもよい。フォルダがなくても注意だけ）。ハーネスのリポジトリで実行すると既定の場所、案件のリポジトリで実行するとその案件の場所になる | operator（人の依頼で） |
| `approve-design.ps1` | 設計の承認：設計項目ごと（`-Items`）か全部（`-All`）を承認し、承認したときの内容を設計書に記録して commit する | operator（人の依頼と確認で） |
| `sync-design.ps1` | 設計の変更をタスクに反映する。`-Mark` で承認後に変わった項目のタスクを「要確認」にし、`-Confirm <タスクID>` で見直しを終える | まとめ役、planner |
| `save-step.ps1` | チャットの決まった依頼の最後に、工程・依頼の版・モデル・ハーネスの版を記録し、その工程の成果を決まった件名で commit する（まとめ役から動いているときは何もしない） | planner、implementer、reviewer |
| `run-project.ps1` | まとめ役。承認済みの設計項目について、影響調査・コピー・タスク分解・結合テスト項目・実装・レビュー・統合までを Copilot CLI で自動で進める。一時的な失敗は1回やり直す。`-Retry <タスクID>` で保留のタスクを再開 | operator（人の依頼と確認で） |
| `copy-sources.ps1` | 承認済みの設計項目の対象ファイルの一覧（`tasks/<案件ID>-files.md`）に従って、既存システムから `01_変更前`・`02_変更後` にコピーし、コピー元・更新日時・SHA256 を `01_変更前/コピー記録.csv` に残す。一覧の誤り・範囲外・未承認は注意を出し、止めない | まとめ役、planner、operator |
| `status.ps1` | 案件ごとの状況（設計の承認、タスク定義のチェック、タスクの状態、統合待ち、差し戻し、結合テスト）と次にすることを表示する | operator、planner（harness-guide） |
| `install-hooks.ps1` | Gitのフックを有効にし、`.harness/` を作る（PCごとに1回） | operator（人の依頼で） |
| `init-shared-knowledge.ps1` | 汎用ナレッジのリポジトリを用意し、`.harness/config.json` にパスを書く | operator（人の依頼で） |
| `run-checks.ps1` | 独自Lint・ソースの形式をまとめて実行し、注意を表示する（止めない。終了コードはいつも 0）。実行回数を `.harness/metrics.json` に記録する | implementer |
| `report-metrics.ps1` | `tasks/metrics/*.csv` から合格率と再実行回数、エージェントの呼び出し回数を集計する | operator（人の依頼で） |
| `check-design.ps1` | 設計書HTMLの書き方（meta、IDの形と重複、`data-from`、見出し）をチェックする | operator、planner |
| `check-tasks.ps1` | タスク定義の必須項目と参照先、状態、承認済みの全詳細設計への対応をチェックする。未承認の設計項目のタスクはエラー。通れば実装を始められる | planner、フック |
| `check-it.ps1` | 結合テスト項目をチェックする（承認済みの全詳細設計への対応） | planner、フック |
| `check-complete.ps1` | 完了確認：全タスクの完了と統合の記録、レビュー、結合テスト項目、対応表を表示し、独自Lint・ソースの形式の注意を参考に添える。`-Merge` で人の判断として main に merge する | operator（人の依頼と確認で） |
| `schedule-tasks.ps1` | 実行順（ウェーブ）を決める。`-CreateWorktrees` で、チェックが通った計画からタスクごとの worktree を作る（要確認のタスクを待つタスクは作らない） | planner、operator |
| `integrate-tasks.ps1` | レビューで合格したタスクを統合ブランチに merge し、worktree を片付ける | operator（人の依頼と確認で） |
| `set-task-status.ps1` | タスクの状態を書き換える（保留にするときなど） | operator（人の依頼で） |
| `search-knowledge.ps1` | 案件と汎用の両方のナレッジから過去の指摘を検索する | planner、reviewer |
| `lint-findings.ps1` | 案件MDの書き方をチェックする | planner、フック |
| `apply-knowledge.ps1` | 判定済みのナレッジ提案を汎用ナレッジに反映する（承認した指摘はすべて G-xxxx） | operator（人の依頼と確認で） |
| `search-impact.ps1` | 過去の案件の影響調査の記録と機能の索引を検索する。`-File` で、ファイルがチームの地図のどこに入るかを表示する | planner |
| `record-impact.ps1` | 案件の影響調査の記録と振り返りを汎用ナレッジの `impact/` に残す（`check-complete.ps1 -Merge` から呼ばれる） | operator（人の依頼と確認で） |
| `apply-team-profile.ps1` | planner が下書きしたチームの地図（担当範囲・機能の索引）を確認後に汎用ナレッジの `team/` に反映する | operator（人の依頼と確認で） |
| `build-team-instructions.ps1` | チームの地図から `.github/instructions/team.instructions.md` を作る | まとめ役、new-project、apply-team-profile |
| `lint/run-lint.ps1` | 独自Lintルールを実行する。`02_変更後` は `01_変更前` から変わった行だけを見る（`-Scope BeforeAfter` は案件全体） | implementer、フック |
| `lint/check-source.ps1` | 02_変更後 のソースの文字コード・改行が 01_変更前 と変わっていないかと、修正箇所が修正コメント（`lint/change-marker.json`）で囲まれているかを確認する | implementer（run-checks 経由）、完了確認 |
| `set-author.ps1` | 修正コメントに入れる担当者の名前を `.harness/config.json` に書く | operator（人の依頼で） |
| `new-project-dialog.ps1` | 案件を作る入力画面（Windows）。案件ID・名前・作る場所と、この案件の既存システム（名前・場所・言語）を入れて案件のリポジトリを作る。前回の作る場所と名前・言語を `projectDefaults` に覚える。`-ValuesFile` で画面を出さずに作る（終了コード 0 作った / 3 キャンセル / 2 画面を出せない / 1 作れなかった） | operator（`/new-project`） |
| `setup-dialog.ps1` | 初期セットアップの入力画面（Windows）。汎用ナレッジ・担当者・NGワードをまとめて入れて保存する（既存システムは扱わない）。`-ValuesFile` で画面を出さずに保存（終了コード 0 保存 / 3 キャンセル / 2 画面を出せない） | operator（`/setup`） |
| `lint/test-rules.ps1` | 独自Lintルールの検出テストを実行する（案件と汎用の両方） | operator、planner |
| `hooks/pre-tool-use.ps1` | Copilotのフック：元のソース（既存システムと 01_変更前）の編集と、担当の範囲（タスクの修正するファイル、`-Agent` 付きでエージェントごとの編集範囲）の外の編集だけを止める | フック |
| `hooks/post-tool-use.ps1` | Copilotのフック：編集したファイルをチェックし、修正を促す | フック |
| `githooks/pre-commit.ps1` | Gitのフック：独自Lintの注意、NGワード（ここだけ止める） | フック |
| `githooks/commit-msg.ps1` | Gitのフック：commitメッセージの形式、ナレッジ本体の変更の注意（止めない） | フック |
| `lib/Harness.psm1` | 共通の関数 | - |

## 書き方の決まり

- Windows PowerShell 5.1 でも動く書き方に限る（`??`、三項演算子、`&&`、`ConvertFrom-Json -AsHashtable` は使わない）
- `.ps1` / `.psm1` は **UTF-8（BOM付き）** で保存する（5.1 が日本語を正しく読むため）
- 読み書きするファイルは UTF-8（BOMなし）
- 変更したら `tests/run-tests.ps1` を実行する（できれば `pwsh` と `powershell` の両方で）
