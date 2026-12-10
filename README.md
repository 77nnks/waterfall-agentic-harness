# waterfall-agentic-dev

ウォーターフォールで進める大規模な既存システム（C/C++/C#）の改修に、GitHub Copilotを使ったエージェント型開発を組み込むためのハーネスです。

> [!NOTE]
> 2026年12月時点の設計案です。まだ運用実績はありません。
> 設計の考え方は [docs/design-overview.md](docs/design-overview.md) にまとめています。

> [!WARNING]
> - **実機での検証前です。** スクリプトとフックのテスト（`tests/run-tests.ps1`）は Linux 上の PowerShell 7.6 / 7.7 で通していますが、Windows・VS Code・Copilot CLI での確認（[docs/verification.md](docs/verification.md) の A1〜A5）はまだ行っていません。モデルIDやフックが受け取る入力の形は、環境に合わせて直す必要がある場合があります
> - **まとめ役（`/harness-run`。裏は `tools/run-project.ps1`）は Copilot CLI をすべての権限（`--allow-all`）で動かします。** エージェントを止めるのは、元のソースを守るフックと担当の範囲を守るフックだけで、Web へのアクセスなどは止めません。最初は [docs/verification.md](docs/verification.md) の A5 の手順で、試し用のリポジトリで動かしてください
> - 客先のソースや設計書を Copilot（クラウドのモデル）に読ませてよいかは、契約と客先のルールを確認してください
> - 無保証です（[LICENSE](LICENSE)）

## 前提

| 項目 | 内容 |
|---|---|
| 開発プロセス | ウォーターフォール（基本設計 → 詳細設計 → 実装 → 結合テスト） |
| ハーネスの範囲 | 設計の点検から、実装の完了と人の完了確認まで（結合テストは項目の作成だけ。実施は次の工程） |
| 作りの方針 | 最小限。人が判断するのは設計の承認と完了確認だけで、ほかのチェックは注意を出すだけで止めない。想定外のことや急な仕様変更があっても、人がいつでも手で進められる |
| 人が判断するところ | 設計の承認（設計項目ごとにできる）と完了確認の2か所。その間は、まとめ役（`/harness-run`）が注意を出しながら最後まで進めるか、チャットで1工程ずつ進める |
| 入口 | VS Code の Copilot Chat の決まった依頼（`/harness-setup`、`/harness-new-project`、`/harness-approve`、`/harness-run`、`/harness-complete` など）。PowerShell のコマンドは人が打たず、操作役のエージェントが裏で実行する |
| 進め方の再現性 | エージェントへの依頼は、工程ごとの決まった依頼（スキル `.github/skills/<工程>/`。Copilot ハーネスで `/` から呼べる）。チャットの `/harness-step-impact` などでも、まとめ役でも同じ文面を使い、依頼の版・モデル・ハーネスの版を記録する |
| ファイルの管理 | 1案件＝1リポジトリ。既存システムから対象のファイルを `01_変更前`・`02_変更後`（システム名＋元の相対パス）にコピーし、`02_変更後` を直す |
| 対象 | 大規模な既存システムへの機能追加・改修 |
| バージョン管理 | ローカルGit（このリポジトリはハーネスのひな形として公開用に置いている） |
| エージェント | GitHub Copilot（VS Code の Copilot ハーネス、まとめ役からは Copilot CLI） |
| テスト | 単体テストなし。ビルドと静的解析（cppcheck など）はハーネスでは行わず、既存の仕組みで別に実行する。ハーネスは独自Lintとソースの形式の注意と、レビューで確かめる |
| 既存システム | 複数可（例：EC は C/C++、UI は C#）。場所も言語も別々に、案件ごとに指定する（案件を作るときの入力画面で） |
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
│   │   ├── reviewer.agent.md         #    レビュー（上位モデル）
│   │   └── operator.agent.md         #    操作役：人が依頼で頼んだ操作を、決まったスクリプトで行う
│   ├── skills/                       # ③ スキル
│   │   ├── harness-start/ harness-setup/ harness-new-project/ harness-approve/ harness-run/ harness-complete/ …
│   │   │                             #    人が / で呼ぶ依頼（【人の操作】）
│   │   ├── harness-step-impact/ harness-step-tasks/ harness-step-test-items/ harness-step-implement/ …
│   │   │                             #    工程ごとの依頼（【1工程ずつ】。まとめ役も同じ文面）
│   │   │                             #    ↓ ここから下は、エージェントが中で使うスキル（/ の候補に出ない）
│   │   ├── harness-design-checklist/   #    設計書の点検
│   │   ├── harness-task-breakdown/     #    タスク分解
│   │   ├── harness-check-and-retry/    #    チェック・再実行・エスカレーション
│   │   ├── harness-review-diff/        #    diffのレビュー
│   │   ├── harness-search-knowledge/   #    過去指摘の検索
│   │   ├── harness-team-profile/       #    チームの担当範囲と過去の影響調査
│   │   ├── harness-propose-knowledge/  #    ナレッジ取り込みの提案
│   │   └── harness-guide/              #    状況の確認と次にすることの案内
│   └── hooks/harness.json            # ④ Copilotのフック
├── .githooks/                        # ④ Gitのフック（pre-commit、commit-msg）
├── templates/                        # tasks.md、案件MD、提案ファイルなどのテンプレート
├── knowledge/                        # 案件MD（projects）・取り込みの提案（inbox）。承認した指摘は汎用ナレッジへ
├── lint/                             # 独自Lintルール、検出テスト
├── docs/
│   ├── design-overview.md            # 設計の考え方
│   ├── operation-manual.md           # 運用マニュアル（1案件の進め方）
│   ├── roadmap.md                    # 今後の予定
│   ├── verification.md               # 実機での確認手順
│   └── design/                       # 設計書（HTML）
├── tasks/                            # タスク定義
├── tools/                            # 裏で動くスクリプト（PowerShell。人は直接実行しない）
├── samples/                          # サンプル案件（設計書、タスク、指摘、提案）
└── tests/                            # スクリプトとフックの動作確認
```

案件の進め方は [docs/operation-manual.md](docs/operation-manual.md)、スクリプトの一覧は [tools/README.md](tools/README.md)、今後の予定は [docs/roadmap.md](docs/roadmap.md) を見てください。

## 全体フロー

人がすることは、案件を始める（`/harness-new-project`）、設計を承認する（`/harness-approve`、ゲート1）、まとめ役を動かす（`/harness-run`）、完了確認で merge する（`/harness-complete`、ゲート2）の4つで、どれも Copilot Chat で頼みます。その間は、まとめ役が影響調査から統合までを自動で進めます。

![1案件の流れと人の出番](docs/images/project-flow.svg)

止まったとき・保留が出たときの対応：

![止まったときの人の対応](docs/images/intervene.svg)

図とコマンドを1ページにまとめた利用ガイドが [docs/user-guide.html](docs/user-guide.html) にあります。GitHub ではソースが表示されるので、手元に clone してブラウザで開いてください（導入先では `docs/harness/user-guide.html`）。

## 導入手順

![新しい環境への導入](docs/images/setup.svg)

前提：Windows、Git for Windows、VS Code（GitHub Copilot）、PowerShell 7（`pwsh`）。まとめ役を使うなら Copilot CLI。静的解析（cppcheck など）とビルドはハーネスでは行わないので、入っていなくても進められます。リポジトリはローカルだけで管理できます（GitHub などのリモートは使いません。`git init` しただけのリポジトリでも、最初の commit は自動で作ります）。まとめ役を使うときは、Copilot CLI に案件のリポジトリを置くフォルダごと信頼させます（タスクの worktree がリポジトリの隣にできるため。`/harness-setup` の診断で確かめられる）。VS Code でフォルダを開くときは「信頼する」を選びます（Copilot のセッションでは、フックは信頼したフォルダでしか動かないため）。

**人は PowerShell のコマンドを打ちません。** 操作はすべて VS Code の Copilot Chat で、決まった依頼（`/harness-setup` など）を使って頼みます。依頼を受けた操作役（`operator` エージェント）が、裏で決まったスクリプト（`tools/*.ps1`）を実行し、結果をまとめて返します。設計の承認と main への merge は、操作役が中身を見せて「はい」を待ってから行います。

**覚えるのは `/harness-start` だけです。** VS Code の Copilot Chat（Session Target は既定の Copilot、Agent は既定の Agent のまま）で `/harness-start` を使うと、今いる場所と進み具合を見て、次に使う依頼を1つ案内します。迷ったら、いつでも `/harness-start` です。

依頼はスキルとして入っていて、`/` で呼べます。候補の説明の頭で見分けます。

| 印 | 何か | 例 |
|---|---|---|
| 【まずこれ】 | 次に使う依頼の案内 | `/harness-start` |
| 【人の操作】 | 人が判断する・頼む操作。ゲート1・2 も含む | `/harness-setup`、`/harness-new-project`、`/harness-approve`、`/harness-run`、`/harness-complete` |
| 【1工程ずつ】 | まとめ役（`/harness-run`）を使わずに、工程を1つずつ進めるとき | `/harness-step-impact`、`/harness-step-tasks`、`/harness-step-worktrees`、`/harness-step-implement`、`/harness-step-review` |

スキルを人が選んだり指定したりする必要はありません。依頼を使うと、担当のエージェント（operator・planner・implementer・reviewer）に任され、そのエージェントが必要なスキル（harness-design-checklist、harness-task-breakdown など。`/` の候補には出ない）を自分で使います。

**1. ハーネスを手元に置く**

```sh
git clone https://github.com/77nnks/waterfall-agentic-harness.git C:\dev\waterfall-agentic-harness
```

GitHub に届かない環境では、届くPCで ZIP をダウンロードして持ち込み、展開してから `git init` と最初の commit をします。

**2. 初期セットアップ（PCごとに1回）**

ハーネスのリポジトリを VS Code で開き、Copilot Chat で `/harness-setup` を使います。Windows の入力画面が開くので、次のことを入れて「保存する」を押します（Git のフックもここで有効になります）（今の設定が最初から入っています。フォルダは「参照…」で選べます）。最後に環境の診断の結果と、足りないものの直し方がチャットに出ます（何があっても止めません）。入力画面を出せない環境では、チャットで聞かれます。既存システムの場所は、ここではなく案件を作るとき（`/harness-new-project`）に指定します。

| 入れること | 中身 | なくても |
|---|---|---|
| 汎用ナレッジの置き場所 | 案件をまたいで引き継ぐ指摘と Lint ルールの置き場所（案件のリポジトリの外）。なければ作る | 指摘は案件の中だけに残る |

答えは `.harness/config.json` に入ります（Git には入りません）。修正コメントの形（識別子）はハーネスでは決めません。現場の決まりを確かめたいときは、独自Lintのルールに足します（`lint/README.md`）。エージェントのモデルIDは、VS Code で `.github/agents/*.agent.md` の model の行を編集し、補完に出る値に合わせます。

**3. 案件ごと**

ハーネスのリポジトリの Copilot Chat で `/harness-new-project` を使います。入力画面が開くので、次を入れて「案件を作る」を押します。

| 入れること | 中身 |
|---|---|
| 案件ID・案件名 | 例：P-2026-07、設定読み込みの改修 |
| 作る場所 | この下に `<案件ID>` のフォルダができる（前回の場所が最初から入っている） |
| 既存システム | この案件でベースにするシステムごとに、名前（EC、UI など）、ソースの場所（「参照…」で選ぶ）、言語（`cpp` / `c` / `csharp` / `other`）。EC と UI のように、場所も言語も違うものを並べられる。前回の名前と言語が最初から入っているので、ふつうは場所を選ぶだけ |

既存システムの場所は案件ごとに違うので、初期セットアップでは扱わず、案件を作るたびにここで指定します。`<作る場所>\<案件ID>` に案件のリポジトリができ、ハーネスと設定、NGワード、この案件の既存システムの場所が入ります。案件の途中で場所を変えるときは、案件のリポジトリで `/harness-systems` を使います。

できたフォルダを VS Code で開き、以降はそのフォルダの Copilot Chat で進めます。

**以前の環境から持ち込むとき**

- 汎用ナレッジ：フォルダを `.git` ごとコピーし、`/harness-setup` の入力画面でその場所を入れる
- 進行中の案件のリポジトリ：ハーネスのリポジトリで `/harness-update` を使い、ハーネスを新しい版にする（`.github/copilot-instructions.md` など案件で書き換えるファイルは残る）

以前の版（チェックで止める作り）は、ブランチ `archive/v1-full` に残しています。

実機での確認項目は [docs/verification.md](docs/verification.md)（導入先では `docs/harness/verification.md`）にまとめています。ハーネス自体の動作確認は、このリポジトリで `tests/run-tests.ps1` を実行します（ハーネスを直す人向け）

## 1案件の流れ
詳しい手順は [docs/operation-manual.md](docs/operation-manual.md) にあります。迷ったら Copilot Chat で `/harness-start` を使うか、「次は何をすればいい？」と聞いてください。

| 段階 | すること | Copilot Chat で使う依頼 |
|---|---|---|
| 開始 | 入力画面で、案件ID・名前・作る場所と、この案件の EC・UI の場所を指定する。案件のリポジトリ、統合ブランチ `release/<案件ID>`、ひな形、`01_変更前`・`02_変更後` ができる | `/harness-new-project`（ハーネスのリポジトリで） |
| 設計 | 人が設計書HTMLを書き、`planner` に点検を頼む。できた設計項目から承認する（**設計の承認**）。仕様が出そろう前でも、承認済みの項目から先に進める。承認後に項目が変わると、その項目のタスクは「要確認」になる | `/harness-design-review`、`/harness-approve` |
| 自動で進める | まとめ役を動かす（項目を追加で承認したら、もう一度）。承認済みの項目について、影響調査 → コピー → タスク分解・結合テスト項目 → 実装 → レビュー（差し戻しは2回まで）→ 統合を進める。チェックの注意では止まらず、最後に注意と人がすることをまとめて返す。レビューで直らないタスクは保留にして人に戻す | `/harness-run` |
| 完了確認 | 全タスクの完了・レビュー・対応表と、独自Lint・ソースの形式の注意（参考）を見せる。人が判断し、「はい」なら main に merge する（**完了確認**） | `/harness-complete` |
| ナレッジ | 案件の後でまとめて、案件MDを書き、`planner` に提案させ、人が判定して反映する。承認した指摘はすべて汎用ナレッジに入り、次の案件に引き継がれる | `/harness-knowledge`、`/harness-apply-knowledge` |
| チームの範囲 | planner が下書きしたチームの担当範囲の地図と機能の索引を、人が確かめて反映する。他チームの範囲のファイルを「変更」にすると注意を出す | `/harness-team-map`、`/harness-apply-knowledge` |
| 状況 | 今いる場所と進み具合を見て、次に使う依頼を1つ返す | `/harness-start`（どのリポジトリでも、いつでも） |

チャットで1工程ずつ進めることもできます。`/harness-step-impact` → `/harness-step-tasks` → `/harness-step-test-items` → `/harness-step-worktrees` → `/harness-step-implement` → `/harness-step-review` → `/harness-step-integrate` の順に、工程ごとの決まった依頼を使います（運用マニュアルの「チャットで1工程ずつ進めるとき」）。

裏で動くスクリプトの一覧は [tools/README.md](tools/README.md) にあります。人が直接実行する必要はありません。

## サンプル

`samples/` に、設計書・対象ファイルの一覧・`01_変更前`/`02_変更後`・タスク・結合テスト項目・案件MD・判定済みの提案の一式があります（`knowledge/findings/F-0001.md` は、以前の版で案件ごとにためていた指摘の例です）。`tests/run-tests.ps1` は、このサンプルで一時リポジトリを作って動作を確認します。

`samples/trial/` は、実機での確認（[docs/verification.md](docs/verification.md) の A5）に使う試し用の一式です。`start-trial.ps1 -Dir <フォルダ>` で、試し用の既存システムと、承認済みの設計書を置いた案件のリポジトリを作ります。

## 決めごと（抜粋）

- 1案件＝1リポジトリ。既存システムから対象のファイルを `01_変更前`・`02_変更後` にコピーし、`02_変更後` を直す
- 人が判断するのは設計の承認と完了確認だけ。チェックは注意を出すだけで、作業を止めない
- フックで止めるのは、元のソース（既存システムと 01_変更前）の編集と、担当の範囲（タスクの修正するファイル、エージェントごとの編集範囲。操作役はハーネスのスクリプトの実行だけ）の外の操作だけ
- レビューの差し戻しは2回まで。超えたら保留にして人に戻す
- タスクの粒度は1関数〜1ファイルの修正
- タスクは最初から並行実行する。修正するファイルが重なるタスクは自動で直列にする
- ビルドと静的解析はハーネスでは行わない。独自Lintは `01_変更前` から変わった行だけを見る
- ソースの文字コード（Shift_JIS など）と改行コードは変えない（`tools/lint/check-source.ps1` が注意を出す）。修正コメントは既存の書き方に合わせ、形の決まりは独自Lintのルールで確かめる
- 言語の版は C++17 まで、C# 7.3（.NET Framework 4.x）まで
- 承認した指摘と Lint ルールは、案件のリポジトリの外の汎用ナレッジ（`.harness/config.json` のパスで参照）に入れ、次の案件に引き継ぐ
- エージェントの権限はcommitまで。mainへのmergeは人が完了確認で行う
- 承認した指摘の汎用ナレッジへの反映は、人が反映スクリプトで行う
- commitメッセージの件名には `[T-001]` / `[KNOWLEDGE]` / `[TASKS]` / `[HARNESS]` / `[DOCS]` を付ける（なければ注意）。Git のフックは注意を出すだけで、commit は止めない

## ライセンス

[MIT License](LICENSE)
