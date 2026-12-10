# ロードマップ

## 第1段階（済）：骨格と設定

- 常時ルール（`AGENTS.md`、`.github/copilot-instructions.md`、`.github/instructions/`）
- 役割エージェント（planner / implementer / reviewer）
- 工程Skill（design-check、task-breakdown、check-and-retry（旧 build-and-check）、review-diff、search-knowledge、propose-knowledge）
- テンプレート（tasks、エスカレーション票、案件MD、ナレッジ提案、設計書HTML、Lintルール）
- 設計の考え方（`docs/design-overview.md`）

## 第2段階（済）：スクリプトとフック

| 項目 | 置き場所 |
|---|---|
| タスク定義のチェック | `tools/check-tasks.ps1` |
| 並行実行の判定と worktree の作成 | `tools/schedule-tasks.ps1` |
| 案件MDのチェック | `tools/lint-findings.ps1` |
| ナレッジの反映 | `tools/apply-knowledge.ps1` |
| 独自Lintルールの実行・検出テスト | `tools/lint/run-lint.ps1`、`tools/lint/test-rules.ps1` |
| 編集の制限（ナレッジ本体、設計書、ベースライン、フック、タスクの範囲外） | `.github/hooks/harness.json`、`tools/hooks/pre-tool-use.ps1` |
| 編集後のチェック（tasks、案件MD、ソースのLint） | `tools/hooks/post-tool-use.ps1` |
| commit前チェック（Lint、ベースライン、NGワード） | `.githooks/pre-commit`、`tools/githooks/pre-commit.ps1` |
| commitメッセージのチェック（タスクID、ナレッジ本体の変更） | `.githooks/commit-msg`、`tools/githooks/commit-msg.ps1` |
| 動作確認 | `tests/run-tests.ps1` |

案件MDを指摘1件ずつのファイルに分割するスクリプトは、承認ゲートを通す流れ（案件MD → 提案 → 判定 → 反映）にしたため作らない。

## 第2.5段階（済）：未決定事項の実装

| ID | 内容 | 置き場所 |
|---|---|---|
| B1 | 計画が承認済み（`status: 承認済み`）でなければ worktree を作らない | `tools/schedule-tasks.ps1` |
| B2 | tasks ファイルに「状態」欄（未着手 / 実装中 / 保留 / 完了）。スクリプトが書き換えて `[TASKS]` で commit | `schedule-tasks`、`integrate-tasks`、`set-task-status` |
| B3 | planner・reviewer の編集範囲を、エージェントごとのフックで制限 | `.github/agents/*.agent.md` の `hooks`、`tools/hooks/pre-tool-use.ps1 -Agent` |
| B4 | 汎用ナレッジは submodule を使わず、`.harness/config.json` のパスで参照（今はローカル、将来は共有フォルダ） | `tools/init-shared-knowledge.ps1`、`tools/search-knowledge.ps1` |
| B5 | 外部の静的解析は、変更した行の警告だけを報告 | `tools/lint/run-static-analysis.ps1`、`lint/static-analysis.json` |
| C1 | レビューで合格したタスクを `release/<案件ID>` に merge し、worktree を片付ける | `tools/integrate-tasks.ps1` |
| C2 | レビュー結果は `tasks/reviews/<タスクID>.md`、結合テスト項目は `tasks/<案件ID>-it.md` | `templates/review.md`、`templates/integration-test.md` |

## 第2.6段階（済）：ビルドと測定

| ID | 内容 | 置き場所 |
|---|---|---|
| A4 | ビルド手順（MSBuild、make・独自スクリプト）を設定ファイルに書き、出力をビルドログに保存。ログのコンパイラ警告（MSVC・gcc形式）を変更行だけチェック。cppcheck は入っていれば使う（**第2.8段階でビルドの仕組みは削除**） | `lint/static-analysis.json` |
| C3 | 試行の回数を記録し、合格率・一発合格率・平均再実行回数・保留数を集計 | `tools/run-checks.ps1`、`tools/report-metrics.ps1`、`tasks/metrics/` |

## 第2.7段階（済）：全体の作りこみ

| 分類 | 内容 | 置き場所 |
|---|---|---|
| 工程の強化 | 設計書HTMLの書き方チェック（meta の project・status、IDの形と重複、`data-from`）。設計項目IDは案件ごとに独立 | `tools/check-design.ps1` |
| 工程の強化 | ゲート0の強制：設計書が承認済みでなければ、タスク定義がエラーになり、worktree も作れない | `tools/check-tasks.ps1` |
| 工程の強化 | 結合テスト項目のチェック（全詳細設計への対応、実施済みなら結果・実施日・実施者） | `tools/check-it.ps1`、フック |
| 工程の強化 | 出荷判定（ゲート2）の7項目をまとめて判定し、結果を残す | `tools/check-release.ps1`（**第2.8段階で完了確認 `check-complete.ps1` に置き換え**） |
| 導入と運用 | 対象のリポジトリへの導入と更新、環境の診断、案件の開始 | `tools/install-harness.ps1`、`tools/doctor.ps1`、`tools/new-project.ps1` |
| 使いやすさ | 案件の状況と次にすることの表示、Copilot への「次は何をすればいい？」に答える Skill | `tools/status.ps1`、`.github/skills/harness-guide/` |
| 運用マニュアル | 役割、工程ごとの手順、困ったとき、調整、導入と更新 | `docs/operation-manual.md` |

## 第2.8段階（済）：ハーネスを薄くする

人の手を最小限にし、ゴールを「実装の完了と、独自Lint・cppcheck の結果の確認」までに絞りました。

| ID | 決定 | 置き場所 |
|---|---|---|
| D1 | 承認・合格の記録をエージェントが書けないようにする：planner はレビュー結果を書けない、完了確認の結果はエージェントが書けない、`check-complete -Merge` はエージェントが実行できない。「完了」の状態だけを書き換えても、統合の記録がなければ完了確認で見つかる | `tools/hooks/pre-tool-use.ps1`、`tools/check-complete.ps1` |
| D2 | 設計変更は仕組みを作らず運用で対応（人が直し、planner が影響を洗い出す。漏れは check-tasks と完了確認で検出） | `docs/operation-manual.md`、task-breakdown Skill |
| D3 | 客先のソースと設計書を Copilot に読ませることは許可済み | - |
| D4 | ビルドの仕組みを削除。機械チェックは独自Lint＋cppcheck（必須） | `tools/run-checks.ps1`、`lint/static-analysis.json` |
| D5 | 人が止めるのは「設計の承認」と「完了確認」だけ。計画は `check-tasks.ps1` が通れば自動で開始（全詳細設計への対応を必須にした）。ナレッジの判定はゲートにしない | `tools/schedule-tasks.ps1`、`tools/check-tasks.ps1` |
| D6 | 出荷判定を完了確認に置き換え、`-Merge` で main への merge まで行う。結合テストは項目の作成だけ（実施と結果の記録はハーネスの範囲外） | `tools/check-complete.ps1`、`tools/check-it.ps1` |
| D7 | 納品物の形式はハーネスの対象外。複数案件の競合は運用（先に完了した案件から merge）。人が引き取ったタスクも同じチェックとレビューを通す | `docs/operation-manual.md` |

## 第2.9段階（済）：まとめ役と変更前後のフォルダ

| ID | 決定 | 置き場所 |
|---|---|---|
| E1 | まとめ役で全自動にする。設計の承認の後から、影響調査・コピー・タスク分解・結合テスト項目・実装・レビュー・統合まで。同時実行数は上限なし、Copilot CLI の権限は `--allow-all`、差し戻しは2回まで | `tools/run-project.ps1` |
| E2 | ビルドしない代わりに、コンパイルの整合（型・include・シグネチャ・呼び出し元）を reviewer の観点に加える | review-diff Skill |
| E3 | C# は独自Lint＋レビューのまま | - |
| E4 | エージェントごとのフックが動くかは実機で確認する（Copilot CLI ではドキュメントで説明されている） | `docs/verification.md` A3・A5 |
| E5 | ファイルは1案件＝1リポジトリで、`01_変更前`・`02_変更後`（システム名＋元の相対パス）に置く。影響調査は planner、コピーは自動。既存システムは読むだけ（フックで止める）。Lint と cppcheck は `01_変更前` から変わった行だけを見るので、include が見つからない警告などは問題にしない。既存システムに戻すのは範囲外 | `tools/add-system.ps1`、`tools/copy-sources.ps1`、`templates/target-files.md` |
| E6 | バックアップはハーネスの対象外 | - |
| E7 | エージェントの呼び出し回数を記録する（止めはしない） | `tasks/metrics/<案件ID>-agents.csv`、`tools/report-metrics.ps1` |
| E8 | 他のメンバーへの展開は後で考える | 第3段階 |

## 第2.10段階（済）：1案件＝1リポジトリに合わせた整理

| ID | 決定 | 置き場所 |
|---|---|---|
| F1 | 承認した指摘と Lint ルールは、すべて汎用ナレッジに入れる（案件／汎用の区別をなくす。「共有」欄は属性として残す）。却下の記録も汎用ナレッジへ | `tools/apply-knowledge.ps1`、`tools/init-shared-knowledge.ps1` |
| F2 | `new-project.ps1 -Dir` が案件のリポジトリを作り、ハーネスを入れ、ハーネスのリポジトリの `.harness/config.json` をコピーしてフックを有効にする。Lint のベースラインは削除 | `tools/new-project.ps1`、`tools/lint/run-lint.ps1` |
| F3 | エージェントが失敗して何も変わっていなければ、少し待って1回だけやり直す | `tools/run-project.ps1` |
| F4 | `run-project.ps1 -Retry <タスクID>` で保留のタスクを再開する | `tools/run-project.ps1` |
| F5 | コピー元・更新日時・SHA256 を `01_変更前/コピー記録.csv` に残す（記録だけ） | `tools/copy-sources.ps1` |
| F6 | サンプルを変更前後のフォルダの形に直す | `samples/` |

## 第2.11段階（済）：instructions の拡充と、文字コード・修正コメント

| 内容 | 置き場所 |
|---|---|
| C/C++ の instructions：C++17 まで、文字コードと改行を保つ、修正コメント（`.c`・`.cpp` だけ）、TCHAR・64bit・インクルードガード | `.github/instructions/cpp.instructions.md` |
| C# の instructions：.NET Framework 4.x・C# 7.3 までで使えない構文と API の表 | `.github/instructions/csharp.instructions.md` |
| ハーネスのファイルの instructions（tasks、knowledge、lint、PowerShell） | `.github/instructions/` |
| 文字コード・改行が 01_変更前 と変わっていないか、修正箇所が修正コメントで囲まれているかの確認（run-checks・完了確認） | `tools/lint/check-source.ps1`、`lint/change-marker.json`（仮の書式） |
| 独自Lint が Shift_JIS のソースも読めるようにした | `tools/lib/Harness.psm1`（`Read-SourceText`） |
| 修正コメントに入れる担当者の名前 | `tools/set-author.ps1` |

修正コメントの書式は仮です。現場の決まりが分かったら `lint/change-marker.json` を書き換えます。

## 第2.12段階（済）：全体の再点検

| 内容 | 置き場所 |
|---|---|
| エージェントの外部への通信（Web のツール、curl、Invoke-WebRequest、git push・fetch など）をフックで止める | `tools/hooks/pre-tool-use.ps1`、`.github/hooks/harness.json` |
| planner と reviewer は commit・ブランチ操作をしない（まとめ役の commit と衝突しないため） | `tools/hooks/pre-tool-use.ps1`、agent ファイル |
| 新しく作るファイルの文字コード・改行は、同じフォルダの既存のファイルに合わせる（確認つき） | `tools/lint/check-source.ps1` |
| 同時に動かすエージェントの数の上限を設定できる（既定は上限なし） | `.harness/config.json` の `agent.maxParallel` |
| 古い記述（ソースの形式のチェック、ベースライン、計画の承認）を整理 | 各ドキュメント |

## 第2.13段階（済）：チームの担当範囲を学ぶ

いろいろなチームのソースが混ざった既存システムで、過去の案件の影響調査から自チームの範囲を学び、ハーネスをチームに合わせる。

| 内容 | 置き場所 |
|---|---|
| A. 影響調査の記録（対象ファイルと結果、他チームへの依頼、対象外）を、完了確認の merge で汎用ナレッジに残す | `tools/record-impact.ps1`、`check-complete.ps1 -Merge` |
| B. 振り返り（調べすぎ・後から追加の件数）を記録し、集計する | `tools/record-impact.ps1`、`tools/report-metrics.ps1` |
| C. 担当範囲の地図（自チーム・他チーム・対象外）。planner が下書きし、人が反映する。他チームの範囲・対象外のファイルを「変更」にするとコピーで止める（「範囲外の変更」と理由があれば通す） | `team/scope.json`、`tools/apply-team-profile.ps1`、`tools/copy-sources.ps1` |
| D. 機能の索引（機能、入口、関連ファイル）と、過去の記録の検索 | `team/features.md`、`tools/search-impact.ps1` |
| E. 地図と索引を載せたチームの instructions と、影響調査の手順の Skill | `tools/build-team-instructions.ps1`、`.github/skills/team-profile/` |

## 第2.14段階（済）：進め方の再現性

ハーネスは薄いまま、チャットで進めても、まとめ役で進めても、同じ手順・同じ指示で動くようにする。

| 内容 | 置き場所 |
|---|---|
| 工程ごとの決まった依頼。チャットでは `/impact` などで呼び、まとめ役も同じ文面を使う | `.github/prompts/*.prompt.md`、`Get-StepPrompt` |
| 依頼の版・モデル・ハーネスの版を、チャットとまとめ役の両方で記録する。依頼の最後に、工程の成果を決まった件名で commit する | `tools/save-step.ps1`、`tasks/metrics/<案件ID>-agents.csv` |
| 設計項目ごとの承認。仕様が出そろう前でも、承認済みの項目から影響調査・タスク分解・実装に進める。完了確認は全項目の承認が必要 | `tools/approve-design.ps1`、`check-tasks.ps1`、`copy-sources.ps1`、`check-complete.ps1` |
| 承認後に設計項目が変わったら、その項目のタスクを「要確認」にし、承認し直したら planner が見直す | `tools/sync-design.ps1`、`.github/prompts/design-change.prompt.md` |
| コピーと worktree の作成を、planner に任せられるようにする（統合・merge・承認・ナレッジの反映は人のまま） | planner の agent ファイル、`wave` の依頼 |

## 第2.15段階（済）：総点検（ループと行き止まりの防止）

| 見つけた問題 | 直したこと | 置き場所 |
|---|---|---|
| 全部を承認したあとで足した設計項目が、承認なしで「承認済み」になる | 項目ごとの承認を使った設計書では、meta の status を項目の承認に使わない | `Get-DesignInfo` |
| 設計書全体だけを承認していた設計書で1項目を承認すると、ほかの項目が未承認に変わる | 項目ごとの承認に移すとき、承認済みだった項目もそのまま記録する | `approve-design.ps1` |
| 人が承認し直さなくても、要確認のタスクを見直し済みにできる（meta だけの承認） | 見直しを終えるには、承認の記録（data-approved）を必須にする | `sync-design.ps1` |
| 要確認になったタスクに、古い設計での「合格」が残り、そのまま統合される | 完了していないタスクの古いレビュー結果を消す（完了したタスクのものは残す） | `sync-design.ps1` |
| 見直したタスクが、前の差し戻しの回数のせいですぐ保留になる | 見直しを終えたタスクの差し戻しの回数を数え直す | `run-project.ps1` |
| 一度合格したタスクは、差し戻しの修正で何回不合格でも止まるよう表示されない | 最後に合格してから続けて不合格になった回数で数える | `run-checks.ps1` |
| 差し戻しが、implementer の範囲（修正するファイル）では直せない指摘でも出る。チャットでは回数の上限もない | 範囲外の指摘と3回目の差し戻しは「人に確認」にする。レビュー結果に差し戻しの回数を残す | `review-diff`、`review.prompt.md`、`templates/review.md` |
| 合格したのに統合で競合したタスクで、毎回同じところで止まる | そのタスクを保留にし、ほかのタスクの統合を続ける | `run-project.ps1` |
| まとめ役の二重実行や、実行中のチャットの commit が衝突する | 実行中の印（`.harness/run-project.lock`）を置き、二重実行とチャットの記録・commit を止める | `run-project.ps1`、`save-step.ps1` |
| まとめ役を対話シェルで動かすと、記録を止める環境変数がシェルに残る | エージェントのプロセスを起動するときだけ渡す | `run-project.ps1` |
| 基本設計（BD-）が未承認でも、次にすることが「完了確認」になる | 状況の表示でも、すべての項目の承認を見る | `status.ps1` |
| 設計が変わっても、結合テスト項目が見直されない | 設計の変更の見直しに、結合テスト項目も含める | `design-change.prompt.md` |

## 第2.16段階（済）：最小構成への見直し

実際に使ってみて、チェックを重ねて止める作りは、セットアップの段階で止まりやすく（cppcheck の PATH、EC と UI の構成）、アクシデントや急な仕様変更にも弱いことが分かったため、最小限に作り直した。見直し前の版はブランチ `archive/v1-full` に残している。

| 見直したこと | 置き場所 |
|---|---|
| 静的解析（cppcheck）をハーネスから外す（既存の仕組みで別に実行する） | `run-checks.ps1`、`check-complete.ps1`、`integrate-tasks.ps1`、`doctor.ps1` |
| チェックはすべて注意だけにして止めない（run-checks、copy-sources、タスク定義、承認前の書き方、commit メッセージ、診断） | 各スクリプト、Git のフック |
| フックで止めるのは、元のソースを守るものと担当の範囲を守るものだけ。Web・git の操作・スクリプトの実行などは止めない。NGワードの commit だけは Git のフックで止める | `tools/hooks/pre-tool-use.ps1`、`tools/githooks/pre-commit.ps1` |
| セットアップは設定ファイル1つ。既存システムは EC・UI のように場所も言語も別々に書ける。足りないものは注意だけ | `.harness/config.json`、`templates/harness-config.json`、`add-system.ps1 -Lang` |
| まとめ役は残すが、注意では止まらず最後まで進める。未承認の設計項目のタスクは始めない（設計の承認は人のゲート） | `run-project.ps1`、`schedule-tasks.ps1` |
| 完了確認は表示が中心。×（未完了）と △（参考の注意）を見て、人の判断で merge する | `check-complete.ps1` |
| 見直し（12月10日）：結合テスト項目に要確認が残っていれば、状況（/harness-start）の次にすることで答える依頼を示す。README の構成図と planner の表を新しいスキル名に合わせる | `status.ps1`、`README.md`、`planner.agent.md` |
| スキルの名前に harness- を付ける（12月10日）：このハーネスのものだと分かるように、すべてのスキルを harness- で始める。人が使う依頼は `/harness-start` など、1工程ずつの依頼は `/harness-step-impact` など（plan → step-tasks、it → step-test-items、wave → step-worktrees）。記録に残る工程の名前（impact、plan など）は変えない。`install-harness.ps1 -Update` は以前の名前のスキルを片付ける | `.github/skills/`、`Harness.psm1`（Get-StepSkillName）、`install-harness.ps1` |
| 結合テスト項目のレビューと漏れの記録（12月10日）：/it が観点ごとの一覧を返し、人が足した項目は備考に「人が追加」と書く。check-it と完了確認にその数を出し、propose-knowledge は人が足した項目を観点の漏れの候補にする。作り込んでよい範囲・足さない範囲、テストデータの作り方の優先順、計画と実施を分けることを運用マニュアルに置く。設計の原則に「前の工程で済んでいないかを見る」を足す | `check-it.ps1`、`check-complete.ps1`、`it`、`propose-knowledge`、`integration-test.md` |
| 結合テスト項目の観点と要確認（12月10日）：影響範囲の正を影響調査の記録に、期待結果の根拠を設計書に限る。観点（変化・非影響・派生・条件・時系列）の列と、非影響1件以上の警告、「要確認」の節（設計書にない・食い違う振る舞い。作成済みならエラー、/run は注意を出して進む）を足す。reviewer は受け入れ条件を実装に合わせて読み替えない。実施の判定の目安（OK・NG・実行できなかった・要確認）を運用マニュアルに置く。参考：Qiita「QA の漏れを防ぐために影響範囲を設計書に持たせた」の考え方 | `check-it.ps1`、`integration-test.md`、`task-breakdown`、`it`、`reviewer.agent.md` |
| 修正コメントの形を決めない（12月10日）：`lint/change-marker.json` と、START〜END で囲まれているかの専用チェック、担当者名の設定（`set-author.ps1`、入力画面の欄）をなくす。修正コメントは既存の書き方に合わせ、形（識別子）を確かめたいときは独自Lintのルールに足す（`lint/README.md` に例） | `check-source.ps1`、`setup-dialog.ps1`、`cpp.instructions.md`、`lint/README.md` |
| NGワードの仕組みをなくす（12月9日）：運用しないため、pre-commit の NGワードの停止、`.harness/ng-words.txt`、入力画面の欄をなくす。Git のフックは注意だけになり、commit を止めるものはない | `pre-commit.ps1`、`setup-dialog.ps1`、`install-hooks.ps1`、`new-project.ps1` |
| 既存システムは案件ごと（12月9日）：初期セットアップから既存システムを外し、`/new-project` の入力画面（`new-project-dialog.ps1`）で案件ID・名前・作る場所と、この案件の EC・UI の場所・言語を指定する。前回の作る場所と名前・言語を覚える（場所は毎回選ぶ） | `tools/new-project-dialog.ps1`、`setup-dialog.ps1`、`new-project.ps1 -ReplaceSystems`、`doctor.ps1` |
| やり取りの役割分担と入力画面（12月9日）：サブエージェントからの質問は人に届かないので、人に聞くこと・「はい」の確認はメインのエージェント、スクリプトの実行は operator（質問せず「人に聞くこと」を返す）に分ける。工程の依頼も、任されたエージェントは質問しない。初期セットアップは Windows の入力画面（`setup-dialog.ps1`。フォルダの参照、言語の選択）で入れ、出せないときはチャットで聞く | `.github/skills/`、`operator.agent.md`、`tools/setup-dialog.ps1` |
| Copilot ハーネスでの総点検（12月9日）：エージェントごとのフックを Copilot の形（bash / powershell、実行ポリシーの回避つき）にする。スキルの frontmatter を Copilot が読む項目だけにし（metadata をやめ、担当は本文の先頭で示す）、サブエージェントを呼べないときは Agent の切り替えを案内する。/run は待ち時間で戻っても最後まで待つ。実機確認に、フォルダの信頼、Agent は既定のまま、Copilot ハーネスのモデルIDを追記 | `.github/agents/`、`.github/skills/`、`Get-StepPrompt`、`docs/verification.md` |
| 依頼をプロンプトファイルからスキルに移す（12月9日）：VS Code の既定の Copilot ハーネスはプロンプトファイルを読まない（Local ハーネスは 2027年2月に削除）。依頼はすべて `.github/skills/<依頼>/SKILL.md`（`/` で呼ぶ。`disable-model-invocation: true`）にし、担当のエージェントは手順の先頭の「この依頼は **<エージェント>** エージェントが行います」（サブエージェントに任せる）で決める。エージェントが中で使うスキルは `user-invocable: false` で `/` の候補から外す。入口を `/start` にまとめ（`/next` は廃止）、`/start-wave` を `/wave` に改名。`-Update` で以前のプロンプトファイルを片付ける | `.github/skills/`、`Get-StepPrompt`、`install-harness.ps1` |
| 総点検の続き（12月9日）：タスクの worktree からのフックの記録（hookLog）を元のリポジトリに残す（worktree と一緒に消えていた）。ハーネスのリポジトリの診断では、信頼したフォルダを示すだけにする。commit-msg の案内をチャットの依頼に直す | `pre-tool-use.ps1`、`doctor.ps1`、`commit-msg.ps1` |
| 総点検（12月9日）：タスクの worktree では、Git に入れない設定（`.harness/config.json`、`.harness/ng-words.txt`）を元のリポジトリから読む（worktree で既存システムの保護と NGワードが効かなかった）。診断で、Copilot CLI が worktree を含む親のフォルダを信頼しているかを確かめる | `Get-HarnessSettingFile`、`Get-HarnessConfig`、`pre-commit.ps1`、`doctor.ps1` |
| ローカルだけのリポジトリでの worktree（12月9日）：commit がない・ハーネスが commit されていないリポジトリでは、最初の commit とハーネスの commit を自動で作る。worktree を作る前に作業中の変更を commit し、手で消した worktree の記録を片付ける。merge 先は main がなければ master。worktree を消せないときは、開いたままのウィンドウを閉じるよう案内する | `Save-HarnessCommit`、`Get-MainBranch`、`new-project.ps1`、`schedule-tasks.ps1`、`integrate-tasks.ps1`、`check-complete.ps1`、`doctor.ps1` |
| 全体の見直し（12月8日）：operator のシェルをハーネスのスクリプト1つずつに制限、まとめ役の実行中は人の依頼の承認・統合・merge を重ねない、VS Code の Local の実行環境のツール名にもフックを対応、スクリプト・テンプレート・エージェント向けの文書に残っていた「人がコマンドを実行する」案内をチャットの依頼に直す | `tools/hooks/pre-tool-use.ps1`、`Test-OtherOrchestrator`、`.github/`、`templates/`、`knowledge/README.md` |
| 人の入口を Copilot Chat の依頼にまとめる。人は PowerShell のコマンドを打たず、`/setup`・`/new-project`・`/systems`・`/approve`・`/run`・`/integrate`・`/complete`・`/apply-knowledge`・`/update-harness` を使う。操作役（operator）が決まったスクリプトを実行し、承認と merge は「はい」を待つ。スクリプトの案内（次にすること、診断の直し方）もチャットの依頼で示す | `.github/agents/operator.agent.md`、`.github/prompts/`、`status.ps1`、`doctor.ps1` |
| 既存システムの場所を案件ごとに指定する（`-System 'EC=<場所>,UI=<場所>'`）。ハーネスのリポジトリの設定は既定になり、案件のリポジトリの設定がその案件の場所になる | `new-project.ps1 -System`、`add-system.ps1`、`status.ps1` |

## 第3段階：運用と測定

- 基準タスクを決め、`report-metrics.ps1` で合格率と再実行の回数を比べる運用を始める
- Lintルールごとの検出回数・抑制回数を記録する
- ナレッジが増えたら、検索をMCPサーバーに置き換える
- 部下など他のメンバーへの展開（入門ガイド、複数人での運用）
- 静的解析（clang-tidy、cppcheck、Roslynアナライザ）の結果にもベースライン差分を適用する

## 確認済みの仕様（2026年12月時点）

| 項目 | 内容 |
|---|---|
| Copilotのフック | `.github/hooks/*.json`（`version: 1`）。`preToolUse` で `permissionDecision: "deny"` を返すと止まる。`powershell` と `bash` のコマンドを別々に書ける |
| エージェントの `model` | 実行環境のモデルID。VS Codeの補完に出る値に合わせる。配列なら先頭から使えるものが選ばれる |
| エージェントの `skills` | Copilotハーネスで、エージェントに読み込むSkillを指定できる |
| `handoffs` | Localハーネスのみ。Copilotハーネスでは使えないため削除した |
| Skillの `context: fork` | 別のサブエージェントで実行する（実験的な機能） |
| エージェントごとのフック | agentファイルの `hooks` に書く。リポジトリのフックに加えて実行される。コマンドは `command`（共通）と `windows` などの環境別で書く |

## 実機で確認が必要な点

手順は [verification.md](verification.md) にまとめています。

- cppcheck が動き、変更した行の警告を読めるか

- `.agent.md` の `model` のモデルID（`gpt-6-luna` など）が、実際の環境の補完と一致するか
- ファイル編集ツール（`create`、`edit`）の引数の形。`.harness/config.json` に `"hookLog": true` を書くと、フックが受け取った入力を `.harness/hook-log.jsonl` に記録するので、それで確認する
- エージェントごとのフック（planner・reviewer の `hooks`）が VS Code の Copilot ハーネスでも動くか（GitHub のドキュメントでは Copilot CLI 向けの機能として説明されている）
- Windows 上の PowerShell 7 で `tests/run-tests.ps1` がすべて通るか（Linux 上の 7.6 と 7.7 では確認済み）
- PowerShell 7 がないPCで Git のフックを使う場合は、Windows PowerShell 5.1 でも通るか
