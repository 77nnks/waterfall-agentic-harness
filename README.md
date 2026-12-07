# waterfall-agentic-dev

ウォーターフォールで進める大規模な既存システム（C/C++/C#）の改修に、GitHub Copilotを使ったエージェント型開発を組み込むためのハーネスです。

> [!NOTE]
> 2026年12月時点の設計案です。まだ運用実績はありません。
> 設計の考え方は [docs/design-overview.md](docs/design-overview.md) にまとめています。

> [!WARNING]
> - **実機での検証前です。** スクリプトとフックのテスト（`tests/run-tests.ps1`）は Linux 上の PowerShell 7.6 / 7.7 で通していますが、Windows・VS Code・Copilot CLI での確認（[docs/verification.md](docs/verification.md) の A1〜A5）はまだ行っていません。モデルIDやフックが受け取る入力の形は、環境に合わせて直す必要がある場合があります
> - **まとめ役（`tools/run-project.ps1`）は Copilot CLI をすべての権限（`--allow-all`）で動かします。** エージェントを止めるのは、元のソースを守るフックと担当の範囲を守るフックだけで、Web へのアクセスなどは止めません。最初は [docs/verification.md](docs/verification.md) の A5 の手順で、試し用のリポジトリで動かしてください
> - 客先のソースや設計書を Copilot（クラウドのモデル）に読ませてよいかは、契約と客先のルールを確認してください
> - 無保証です（[LICENSE](LICENSE)）

## 前提

| 項目 | 内容 |
|---|---|
| 開発プロセス | ウォーターフォール（基本設計 → 詳細設計 → 実装 → 結合テスト） |
| ハーネスの範囲 | 設計の点検から、実装の完了と人の完了確認まで（結合テストは項目の作成だけ。実施は次の工程） |
| 作りの方針 | 最小限。人が判断するのは設計の承認と完了確認だけで、ほかのチェックは注意を出すだけで止めない。想定外のことや急な仕様変更があっても、人がいつでも手で進められる |
| 人が判断するところ | 設計の承認（設計項目ごとにできる）と完了確認の2か所。その間は、まとめ役（`tools/run-project.ps1`）が注意を出しながら最後まで進めるか、チャットで1工程ずつ進める |
| 進め方の再現性 | エージェントへの依頼は、工程ごとの決まった依頼（`.github/prompts/`）。チャットの `/impact` などでも、まとめ役でも同じ文面を使い、依頼の版・モデル・ハーネスの版を記録する |
| ファイルの管理 | 1案件＝1リポジトリ。既存システムから対象のファイルを `01_変更前`・`02_変更後`（システム名＋元の相対パス）にコピーし、`02_変更後` を直す |
| 対象 | 大規模な既存システムへの機能追加・改修 |
| バージョン管理 | ローカルGit（このリポジトリはハーネスのひな形として公開用に置いている） |
| エージェント | GitHub Copilot（VS Code の Copilot ハーネス、まとめ役からは Copilot CLI） |
| テスト | 単体テストなし。ビルドと静的解析（cppcheck など）はハーネスでは行わず、既存の仕組みで別に実行する。ハーネスは独自Lintとソースの形式の注意と、レビューで確かめる |
| 既存システム | 複数可（例：EC は C/C++、UI は C#）。場所も言語も別々に設定ファイルに書く |
| スクリプト | PowerShell 7（`pwsh`）。5.1 でも動く書き方 |

## 構成

```text
.
├── AGENTS.md                         # エージェント共通のルール
├── .github/
│   ├── copilot-instructions.md       # ① 常時ルール（リポジトリ全体）
│   ├── instructions/                 # ① パス別のルール（C/C++、C#、設計書HTML、tasks、knowledge、lint、PowerShell）
│   ├── agents/                       # ② 役割エージェント
│   │   ├── planner.agent.md          #    設計の点検・タスク分解（上位モデル）
│   │   ├── implementer.agent.md      #    実装（実装モデル）
│   │   └── reviewer.agent.md         #    レビュー（上位モデル）
│   ├── skills/                       # ③ 工程Skill
│   │   ├── design-check/             #    設計書の点検
│   │   ├── task-breakdown/           #    タスク分解
│   │   ├── check-and-retry/          #    静的チェック・再実行・エスカレーション
│   │   ├── review-diff/              #    diffのレビュー
│   │   ├── search-knowledge/         #    過去指摘の検索
│   │   ├── team-profile/             #    チームの担当範囲と過去の影響調査
│   │   ├── propose-knowledge/        #    ナレッジ取り込みの提案
│   │   └── harness-guide/            #    状況の確認と次にすることの案内
│   └── hooks/harness.json            # ④ Copilotのフック
├── .githooks/                        # ④ Gitのフック（pre-commit、commit-msg）
├── templates/                        # tasks.md、案件MD、提案ファイルなどのテンプレート
├── knowledge/                        # 案件MD（projects）・取り込みの提案（inbox）。承認した指摘は汎用ナレッジへ
├── lint/                             # 独自Lintルール、検出テスト、修正コメントの書式
├── docs/
│   ├── design-overview.md            # 設計の考え方
│   ├── operation-manual.md           # 運用マニュアル（1案件の進め方）
│   ├── roadmap.md                    # 今後の予定
│   ├── verification.md               # 実機での確認手順
│   └── design/                       # 設計書（HTML）
├── tasks/                            # タスク定義
├── tools/                            # 判定・反映スクリプト（PowerShell）
├── samples/                          # サンプル案件（設計書、タスク、指摘、提案）
└── tests/                            # スクリプトとフックの動作確認
```

案件の進め方は [docs/operation-manual.md](docs/operation-manual.md)、スクリプトの一覧は [tools/README.md](tools/README.md)、今後の予定は [docs/roadmap.md](docs/roadmap.md) を見てください。

## 全体フロー

人がすることは、案件を始める、設計を承認する（ゲート1）、まとめ役を1回実行する、完了確認で merge する（ゲート2）の4つです。その間は、まとめ役が影響調査から統合までを自動で進めます。

![1案件の流れと人の出番](docs/images/project-flow.svg)

止まったとき・保留が出たときの対応：

![止まったときの人の対応](docs/images/intervene.svg)

図とコマンドを1ページにまとめた利用ガイドが [docs/user-guide.html](docs/user-guide.html) にあります。GitHub ではソースが表示されるので、手元に clone してブラウザで開いてください（導入先では `docs/harness/user-guide.html`）。

## 導入手順

![新しい環境への導入](docs/images/setup.svg)

前提：Windows、Git for Windows、VS Code（GitHub Copilot）、PowerShell 7（`pwsh`）。まとめ役を使うなら Copilot CLI。静的解析（cppcheck など）とビルドはハーネスでは行わないので、入っていなくても進められます。

1案件＝1リポジトリです。このハーネスのリポジトリを手元に置き、設定ファイルを1つ書くだけで使えます。

**1. ハーネスを手元に置く**

```sh
git clone https://github.com/77nnks/waterfall-agentic-harness.git C:\dev\waterfall-agentic-harness
```

GitHub に届かない環境では、届くPCで ZIP をダウンロードして持ち込み、展開してから `git init` と最初の commit をします。

**2. 設定ファイルを書く（PCごとに1回）**

`templates/harness-config.json` を `.harness/config.json` にコピーし、既存システムの場所と言語を書きます。EC と UI のように、場所も言語も違うシステムを並べて書けます。

```json
{
  "systems": {
    "EC": { "path": "C:/src/product/EC", "lang": "cpp" },
    "UI": { "path": "D:/repos/product-ui", "lang": "csharp" }
  },
  "sharedKnowledge": "C:/dev/waterfall-knowledge",
  "author": "<担当者名>"
}
```

| 項目 | 中身 | なくても |
|---|---|---|
| `systems` | 既存システムごとの場所（`path`）と言語（`cpp` / `c` / `csharp` / `other`）。読むだけで、エージェントの編集はフックで止める | 影響調査とコピーができない（注意が出る） |
| `sharedKnowledge` | 案件をまたいで引き継ぐ指摘と Lint ルールの置き場所（案件のリポジトリの外）。`tools/init-shared-knowledge.ps1 -Path <フォルダ>` で作れる | 指摘は案件の中だけに残る |
| `author` | `.c`・`.cpp` の修正コメントに入れる担当者の名前 | 修正コメントの注意が出る |

必要なら `.harness/ng-words.txt` に、commit に含めてはいけない語（客先名など）を1行1語で書きます。修正コメントの書式は `lint/change-marker.json` にあります（仮の書式。現場の決まりに合わせて書き換える）。`tools/doctor.ps1` で、足りないものと直し方を確かめられます（何があっても止めません）。

**3. 案件ごと**

```sh
pwsh -NoProfile -ExecutionPolicy Bypass -File tools/new-project.ps1 -Id P-2026-07 -Name 設定読み込みの改修 -Dir C:\dev\projects
```

`C:\dev\projects\P-2026-07` に案件のリポジトリができます。ハーネスと設定ファイル、NGワードがコピーされます。以降は、このフォルダを VS Code で開いて作業します。

案件によってベースにする EC・UI の版（置き場所）が違うときは、`-System` で案件ごとに指定します。ハーネスのリポジトリの設定ファイルの `systems` は既定の場所として使われ、指定した名前だけが置き換わります（言語は既定のものを引き継ぐ）。

```sh
pwsh -NoProfile -ExecutionPolicy Bypass -File tools/new-project.ps1 -Id P-2026-07 -Name 設定読み込みの改修 -Dir C:\dev\projects -System 'EC=C:\src\EC_v3.2,UI=D:\repos\product-ui_v3.2'
```

この案件で使う場所は、案件のリポジトリの `.harness/config.json` に入ります（`tools/status.ps1` に表示される）。案件の途中で変えるときは、案件のリポジトリで `tools/add-system.ps1 -Name EC -Path <場所>` を実行します。ほかの案件と既定の場所には影響しません。

**以前の環境から持ち込むとき**

- 汎用ナレッジ：フォルダを `.git` ごとコピーし、設定ファイルの `sharedKnowledge` にその場所を書く
- NGワード：`.harness/ng-words.txt` は Git に入らないので手でコピーする
- 進行中の案件のリポジトリ：`tools/install-harness.ps1 -Target <案件のリポジトリ> -Update` でハーネスを新しい版にする（`lint/change-marker.json` など案件で書き換えるファイルは残る）

以前の版（チェックで止める作り）は、ブランチ `archive/v1-full` に残しています。

実機での確認項目は [docs/verification.md](docs/verification.md)（導入先では `docs/harness/verification.md`）にまとめています。ハーネス自体の動作確認は、このリポジトリで `tests/run-tests.ps1` を実行します

## 1案件の流れ

詳しい手順は [docs/operation-manual.md](docs/operation-manual.md) にあります。迷ったら `tools/status.ps1` を実行するか、Copilot に「次は何をすればいい？」と聞いてください。

| 段階 | すること | 使うもの |
|---|---|---|
| 開始 | 案件のリポジトリを作り、統合ブランチ `release/<案件ID>`、ひな形、`01_変更前`・`02_変更後` を用意する | `new-project.ps1 -Dir` |
| 設計 | 人が設計書HTMLを書き、`planner` に点検を依頼する（`/design-review`）。できた設計項目から承認する（**設計の承認**）。仕様が出そろう前でも、承認済みの項目から先に進める。承認後に項目が変わると、その項目のタスクは「要確認」になる | `check-design.ps1`、`approve-design.ps1` |
| 自動で進める | まとめ役を実行する（項目を追加で承認したら、もう一度実行）。承認済みの項目について、影響調査 → コピー → タスク分解・結合テスト項目 → 実装 → レビュー（差し戻しは2回まで）→ 統合を進める。チェックの注意では止まらず、最後に注意と人がすることをまとめて表示する。レビューで直らないタスクは保留にして人に戻し、直したら `-Retry <タスクID>` で再開 | `run-project.ps1` |
| 完了確認 | 全タスクの完了・レビュー・対応表と、独自Lint・ソースの形式の注意（参考）を表示する。人が見て判断し、main に merge する（**完了確認**） | `check-complete.ps1 -Report -Merge` |
| ナレッジ | 案件の後でまとめて、案件MDを書き、`planner` に提案させ、人が判定して反映する。承認した指摘はすべて汎用ナレッジに入り、次の案件に引き継がれる | `propose-knowledge`、`apply-knowledge.ps1` |
| チームの範囲 | 影響調査の記録（調べすぎ・後から追加）を案件ごとに残し、planner が下書きしたチームの担当範囲の地図と機能の索引を人が反映する。他チームの範囲のファイルを「変更」にすると注意を出す | `record-impact.ps1`、`apply-team-profile.ps1`、`team-profile` |
| 振り返り | チェックの注意がなくなるまでの回数、エージェントの呼び出し回数、影響調査の調べすぎ・後から追加を集計し、モデルや設定の変更前後で比べる | `report-metrics.ps1` |

チャットで1工程ずつ進めることもできます。`/impact` → `/plan` → `/it` → `/start-wave` → `/implement` → `/review` の順に、工程ごとの決まった依頼を使います（運用マニュアルの「チャットで1工程ずつ進めるとき」）。

## サンプル

`samples/` に、設計書・対象ファイルの一覧・`01_変更前`/`02_変更後`・タスク・結合テスト項目・案件MD・判定済みの提案の一式があります（`knowledge/findings/F-0001.md` は、以前の版で案件ごとにためていた指摘の例です）。`tests/run-tests.ps1` は、このサンプルで一時リポジトリを作って動作を確認します。

`samples/trial/` は、実機での確認（[docs/verification.md](docs/verification.md) の A5）に使う試し用の一式です。`start-trial.ps1 -Dir <フォルダ>` で、試し用の既存システムと、承認済みの設計書を置いた案件のリポジトリを作ります。

## 決めごと（抜粋）

- 1案件＝1リポジトリ。既存システムから対象のファイルを `01_変更前`・`02_変更後` にコピーし、`02_変更後` を直す
- 人が判断するのは設計の承認と完了確認だけ。チェックは注意を出すだけで、作業を止めない
- フックで止めるのは、元のソース（既存システムと 01_変更前）の編集と、担当の範囲（タスクの修正するファイル、エージェントごとの編集範囲）の外の編集だけ
- レビューの差し戻しは2回まで。超えたら保留にして人に戻す
- タスクの粒度は1関数〜1ファイルの修正
- タスクは最初から並行実行する。修正するファイルが重なるタスクは自動で直列にする
- ビルドと静的解析はハーネスでは行わない。独自Lintは `01_変更前` から変わった行だけを見る
- ソースの文字コード（Shift_JIS など）と改行コードは変えない。`.c`・`.cpp` の修正箇所は修正コメントで囲む（`tools/lint/check-source.ps1` が注意を出す）
- 言語の版は C++17 まで、C# 7.3（.NET Framework 4.x）まで
- 承認した指摘と Lint ルールは、案件のリポジトリの外の汎用ナレッジ（`.harness/config.json` のパスで参照）に入れ、次の案件に引き継ぐ
- エージェントの権限はcommitまで。mainへのmergeは人が完了確認で行う
- 承認した指摘の汎用ナレッジへの反映は、人が反映スクリプトで行う
- commitメッセージの件名には `[T-001]` / `[KNOWLEDGE]` / `[TASKS]` / `[HARNESS]` / `[DOCS]` を付ける（なければ注意）。客先名など NGワードを含む commit だけは Git のフックで止める

## ライセンス

[MIT License](LICENSE)
