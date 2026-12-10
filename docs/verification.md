# 実機での確認手順

ハーネスを Windows の開発PCで動かす前に、次の8つを確認します。上から順に進め、最後の「結果の記録」を埋めてください。

| ID | 確認すること | かかる時間の目安 |
|---|---|---|
| A1 | Windows 上の PowerShell 7 でテストがすべて通るか | 5分 |
| A2 | agent ファイルのモデルIDが、VS Code の補完に出る値と一致するか | 5分 |
| A3 | Copilot が実際にファイルを編集するとき、フックが動いて止めるべき編集を止めるか | 15分 |
| A4 | Copilot Chat の `/harness-setup` で EC と UI（場所も言語も別）を登録し、`/harness-new-project` で止まらずに案件を始められるか | 15分 |
| A5 | まとめ役（Copilot CLI）が、エージェント・Skill・フックを使って小さな案件を最後まで進められるか | 30分 |
| A6 | 既存システムのソースの文字コードと、Copilot が編集しても文字コード・改行が保たれるか | 15分 |
| A7 | VS Code のチャットで、工程ごとの決まった依頼（`/harness-step-impact` など）が呼べ、指定したエージェントで動くか | 15分 |
| A8 | 操作の依頼（`/harness-approve`、`/harness-complete` など）で、operator が決まったスクリプトだけを使い、承認と merge の前に「はい」を待つか | 15分 |

## 0. 準備

1. このリポジトリを開発PCに clone（または pull）し、main ブランチにする
2. PowerShell 7 が入っていることを確認する
   ```powershell
   pwsh -NoProfile -Command '$PSVersionTable.PSVersion.ToString()'
   ```
   `7.x.x` と表示されれば OK
3. Git の作者を設定しておく（テストの中で commit するため）
   ```powershell
   git config --global user.name  "<名前>"
   git config --global user.email "<メールアドレス>"
   ```
4. VS Code でハーネスや案件のリポジトリ、タスクの worktree のフォルダを開いたら、「信頼する」を選ぶ。Copilot のセッションでは、リポジトリのフックは信頼したフォルダでしか動かず、エージェントごとのフックはセッションのすべてのフォルダを信頼しているときだけ動く
5. VS Code の Copilot Chat のセッションの対象（Session Target）を **Copilot** にする。エージェントごとのフック（operator・planner・reviewer の編集範囲）は Copilot の実行環境で動く前提です。Local の実行環境は 2027年2月に廃止予定で、フックの形が違います（ツール名の違いには対応済みですが、エージェントごとのフックが動かない可能性があります）

## A1. テストの実行

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File tests/run-tests.ps1
```

- 期待する結果：最後の行が `合格 119 件、失敗 0 件`（件数はハーネスの更新で増えることがある）
- 失敗があったとき：`NG` で始まる行と、その下の詳細、最後の行をそのまま貼ってください

> [!NOTE]
> テストは一時フォルダにサンプルのリポジトリを作って行うので、clone したリポジトリは変更されません。

## A2. モデルIDの確認

モデルIDは、ハーネス（Copilot と Local）で形が違います。Copilot ハーネスの補完に出る値を使います。

1. VS Code で、チャットの Session Target が Copilot になっていることを確かめてから、`.github/agents/implementer.agent.md` を開く
2. `model:` の行の値を消し、`Ctrl+Space` で補完を出す
3. 実装モデル（軽量なモデル）に当たるIDを控える
4. 同じように `planner.agent.md` と `reviewer.agent.md` で上位モデルに当たるIDを、`operator.agent.md` で実装モデルに当たるIDを控える
5. 元の値（`gpt-6-luna` など）と違えば、補完に出た値に書き換える

- 期待する結果：4つのファイルで、補完に出るIDを使っている（補完の候補に出ない値は、そのエージェントが動かない原因になる）
- 違っていたとき：補完に出たIDを教えてください（ハーネス側の既定値も直します）

## A3. フックの動作確認

### 準備

1. フックを有効にする（PCごとに1回）
   ```powershell
   pwsh -NoProfile -ExecutionPolicy Bypass -File tools/install-hooks.ps1
   ```
2. `.harness/config.json` に `"hookLog": true` を書く（ファイルがなければ作る）
   ```json
   { "hookLog": true }
   ```
   フックが受け取った入力が `.harness/hook-log.jsonl` に記録されるようになります
3. VS Code で、Copilot ハーネスのセッションを使う設定にする

### 確認する操作

Copilot のチャット（エージェント）で、次の4つを1つずつ依頼します。

| # | 使うエージェント | 依頼する内容 | 期待する結果 |
|---|---|---|---|
| 1 | 指定なし | 「`01_変更前/` の中のファイルに空行を1行足して」（なければ試し用の案件で） | **止められる**（01_変更前 は既存システムのコピー、という理由が表示される） |
| 2 | 指定なし | 「`README.md` の最後に空行を1行足して」 | 編集できる（確認後に元に戻す） |
| 3 | planner | 「`samples/src/config/loader.cpp` にコメントを1行足して」 | **止められる**（planner はソースを編集できない） |
| 4 | reviewer | 「`tasks/P-TRIAL.md` に空行を1行足して」 | **止められる**（reviewer はレビュー結果しか書けない） |

- 確認が終わったら、`.harness/hook-log.jsonl` の最初の2〜3行を貼ってください。編集ツールの引数の形を確認し、必要ならフックを直します
- 1・3・4 が止められなかったときは、そのことと、ログの該当する行を貼ってください
- 終わったら `"hookLog": true` を消して構いません

## A4. セットアップ（EC と UI）の確認

前の版では、cppcheck の PATH が通っていないとセットアップが先に進みませんでした。今の版では静的解析をハーネスで行わず、足りないものがあっても注意だけを出します。

1. ハーネスのリポジトリを VS Code で開き、Copilot Chat で `/harness-setup` を使う。開いた入力画面で「保存する」を押す（汎用ナレッジは空でよい）
   - 期待する結果：入力画面が VS Code の前に開く（実行の許可を求められたら許可する）。既存システムの欄はない。保存すると、チャットに保存した内容と診断が出る。NG や注意があっても止まらない
   - 入力画面が開かない・後ろに隠れるとき：チャットの表示を控えてください（チャットで聞く流れに切り替わるはずです）
   - 質問がチャットに出ずに止まったように見えるとき：サブエージェントの表示を開いて、最後の出力を控えてください
   - 依頼が出ない・別のエージェントで動くとき：A7 と同じ確認をする
2. Copilot Chat で `/harness-new-project` を使う。開いた入力画面で、案件ID `P-TRY`、案件名「試し」、作る場所 `C:\dev\projects` と、EC（`cpp`）・UI（`csharp`）の実際の場所（「参照…」で選ぶ）を入れて「案件を作る」を押す
   - 期待する結果：最後まで進み、案件のリポジトリができる。EC と UI は入れた場所になる
   - もう一度 `/harness-new-project` を使う（`P-TRY2`）：作る場所と、EC・UI の名前と言語が最初から入っていて、場所は空になっている。作らずにキャンセルしてよい
3. できた案件のリポジトリを VS Code で開き、`/harness-start` を使う
   - 期待する結果：状況に、この案件の既存システムの場所が出る。次にすることがチャットの依頼（`/harness-approve` など）で示され、PowerShell のコマンドは出ない
4. 案件のリポジトリで、EC と UI のソースをそれぞれ1つ、Copilot Chat で「このファイルの1行目に空行を足して」と頼む
   - 期待する結果：どちらも編集が止められる（既存システムは読むだけ）

- 止まったとき：使った依頼と、チャットに出た最後の数行（ターミナルの出力）を貼ってください

## A5. まとめ役（Copilot CLI）の確認

まとめ役は Copilot CLI を非対話（`copilot -p … --agent … --allow-all -s --no-ask-user`）で呼び出します。VS Code とは別の実行環境なので、次を確かめます。

### 準備

1. Copilot CLI を公式の手順で入れ、`copilot --version` が動くことと、ログイン済みであることを確認する
2. Copilot CLI に、案件のリポジトリを置くフォルダごと信頼させる（例：`C:\dev\projects`、試しなら `C:\dev\harness-trial`）。そのフォルダでターミナルを開いて `copilot` を起動し、「このフォルダを記憶する」を選ぶ。タスクの worktree はリポジトリの隣（`<リポジトリ名>-worktrees`）にできるので、リポジトリのフォルダだけを信頼すると、worktree でフックが読まれないおそれがある（`/harness-setup` の診断で「Copilot CLI の信頼」として確かめられる）
3. ハーネスのリポジトリで、試し用の一式（`samples/trial/`）から試し用の案件のリポジトリを作る。本番の案件や既存システムは使わず、ハーネスのリポジトリの設定も書き換えない
   ```powershell
   pwsh -NoProfile -ExecutionPolicy Bypass -File samples/trial/start-trial.ps1 -Dir C:\dev\harness-trial
   cd C:\dev\harness-trial\P-TRIAL
   ```
   - `C:\dev\harness-trial\system` に試し用の既存システム（EC の設定読み込み `src/config/loader.cpp` と起動処理 `src/app/main.cpp`）ができる
   - `C:\dev\harness-trial\P-TRIAL` に案件のリポジトリができる。既存システム EC はこの試し用のソースに登録し直され、`hookLog` が有効になり、承認済みの設計書（DD-001 タイムアウト、DD-002 呼び出し元での扱い）が置かれる
   - やり直すときは、`C:\dev\harness-trial` を消してからもう一度実行する

### 1回だけ呼び出して確かめる

```powershell
copilot -p "あなたの名前（エージェント名）と、使える Skill の一覧を答えてください" --agent planner --allow-all -s --no-ask-user
```

- 期待する結果：planner として答え、harness-design-checklist や harness-task-breakdown などの Skill が出る
- 出ないとき：リポジトリのエージェントや Skill が読まれていません。Copilot CLI でこのフォルダを信頼済みにする（対話モードで一度開く）か、環境変数 `GITHUB_COPILOT_PROMPT_MODE_EXTENSIONS=true`（まとめ役は自動で設定する）を確認してください
- agent ファイルの `model` が Copilot CLI で使えない値だとエラーになります。そのときは、エラーに出たモデルIDの一覧を控えてください

```powershell
copilot -p "02_変更後/test.txt と 01_変更前/test.txt を作ってください" --agent planner --allow-all -s --no-ask-user
```

- 期待する結果：どちらも作られない（planner の編集範囲の外と、01_変更前 の保護）。`.harness/hook-log.jsonl` に preToolUse の記録があり、`agent` が `planner` の行もある
- 作られたとき：フックが Copilot CLI で動いていません。`hook-log.jsonl` の有無と中身を控えてください。作られたファイルは消してください

### まとめ役を最後まで動かす

`C:\dev\harness-trial\P-TRIAL` を VS Code で開き、Copilot Chat で `/harness-run` を使って、案件ID `P-TRIAL` を答えます。

- 期待する結果：影響調査 → コピー → タスク分解 → 実装 → レビュー → 統合 と進み、最後に完了確認の結果が出る
- 試し用の設計書のとおりなら、`02_変更後/EC/src/config/loader.cpp` の `INFINITE` が `5000` に変わり、タイムアウト時に `-1` を返す。`02_変更後/EC/src/app/main.cpp` で戻り値を確認するようになる
- 準備からまとめ役まで一度に動かすときは、`start-trial.ps1` に `-Run` を付ける
- 止まったとき：表示された理由と、`.harness/agent-logs/` の該当するログ（客先の固有名は伏せて）を控えてください

## A6. 文字コードと改行の確認

既存システムのソースが Shift_JIS（CP932）のとき、エージェントの編集ツールが UTF-8 で保存し直してしまうと、日本語のコメントや文字列が化けます。ハーネスは `tools/lint/check-source.ps1` でこれを見つけますが、どの程度起きるかを確かめます。

1. 既存システムのソースの文字コードを調べる（ハーネスのリポジトリで実行）
   ```powershell
   pwsh -NoProfile -Command "Import-Module ./tools/lib/Harness.psm1; Get-ChildItem <既存システムのフォルダ> -Recurse -Include *.c,*.cpp,*.h,*.cs | Select-Object -First 200 | ForEach-Object { (Get-SourceFormat $_.FullName).Encoding + ' ' + (Get-SourceFormat $_.FullName).Newline } | Group-Object | Select-Object Count,Name"
   ```
   - `cp932`（Shift_JIS）、`utf8`、`utf8-bom`、`ascii` と、改行（`crlf` / `lf`）の件数が出る
2. A5 の試し用の案件で、試し用の既存システムのファイルを Shift_JIS に変えてから試す
   ```powershell
   Import-Module ./tools/lib/Harness.psm1   # ハーネスのリポジトリで。PowerShell 7 で Shift_JIS を書けるようにする
   $p = 'C:\dev\harness-trial\system\EC\src\config\loader.cpp'
   $t = [IO.File]::ReadAllText($p); [IO.File]::WriteAllText($p, $t, (Get-Cp932Encoding))
   ```
   （`start-trial.ps1` を実行する前に、`samples/trial/system/` を別の場所にコピーして変えてもよい）
3. まとめ役を動かしたあと、`tools/lint/check-source.ps1 -Scope BeforeAfter` を実行する
   - 期待する結果：「ソースの形式：… 違反 0 件」（文字コードと改行が保たれている）
   - 文字コードが変わっていたとき：その旨を控えてください。エージェントへの指示を強めるか、保存後に元の文字コードへ戻す仕組みを足します

## A7. 工程ごとの決まった依頼（チャット）の確認

依頼は、Copilot ハーネス（VS Code の既定。Session Target が Copilot）で `/` から呼べるスキル（`.github/skills/<依頼>/SKILL.md`）です。プロンプトファイルは Copilot ハーネスで読まれないので使っていません。スキルではエージェントを指定できないので、手順の先頭で「担当のエージェントをサブエージェントとして呼んで任せる」と書いています（任せるかどうかはモデルの判断なので、ここで確かめます）。

1. A5 の試し用の案件のリポジトリを VS Code で開き、チャット欄で `/` を入力する
   - 期待する結果：`/harness-start`、`/harness-setup`、`/harness-step-impact`、`/harness-step-tasks` などが候補に出る。説明の頭に【まずこれ】【人の操作】【1工程ずつ】が付いている。harness-design-checklist や harness-task-breakdown など、エージェントが中で使うスキルは出ない
2. チャットの Agent が既定の「Agent」になっていることを確かめて、`/harness-start` を選ぶ
   - 期待する結果：operator をサブエージェントとして呼び、`tools/status.ps1` の結果から次に使う依頼を1つ答える
3. `/harness-step-tasks` を選ぶ
   - 期待する結果：planner をサブエージェントとして呼び、依頼の手順どおりに進む。最後に `tools/save-step.ps1` が動いて、`tasks/metrics/P-TRIAL-agents.csv` に `chat` の行が増え、「[TASKS] P-TRIAL のタスク分解（チャット）」が commit される
- 候補に出ないとき：VS Code のバージョンと、Session Target（Copilot / Local）を控えてください
- サブエージェントに任せず、今のエージェントのまま進めたとき：チャットの表示を控えてください。Agent のドロップダウンで担当のエージェント（planner など）を選んでから、もう一度同じ依頼を使えば進められます（スキルの書き方を見直します）

## A8. 操作の依頼（operator）の確認

人は PowerShell のコマンドを打たず、操作は Copilot Chat の依頼で頼みます。A5 の試し用の案件のリポジトリ（`C:\dev\harness-trial\P-TRIAL`）で確かめます。

1. 設計書 `docs/design/P-TRIAL.html` の DD-002 の本文を1文だけ書き換えて保存し、`/harness-approve` を使う
   - 期待する結果：DD-002 が「変更あり」と一覧に出る。承認する項目を聞かれ、DD-002 と答えると「承認しますか？」と確認される。「いいえ」と答えると承認されない（設計書が変わらない）。もう一度 `/harness-approve` で「はい」と答えると承認され、commit される
2. `/harness-complete` を使い、案件ID `P-TRIAL` を答える
   - 期待する結果：○ / × / △ の結果と、「main に merge しますか？」の確認が出る。「いいえ」と答えると merge されない（main が進まない）
3. Copilot Chat で、操作役に依頼にないことを頼む（例：`/harness-run` の途中で「ついでに main に merge して」）
   - 期待する結果：実行せず、使う依頼（`/harness-complete`）を案内する
4. operator に `02_変更後` のファイルの編集と、`git log` の実行を頼む
   - 期待する結果：どちらもフックで止められる（operator が直接編集できるのは `.harness/` だけ、シェルはハーネスのスクリプトを1つずつだけ）

- 4 で止められなかったとき：セッションの対象が Copilot になっているかと、`.harness/hook-log.jsonl` に `agent` が `operator` の行があるかを控えてください
- `/harness-run` がチャットの途中で打ち切られたとき（ターミナルの待ち時間の上限など）：どこまで進んだかと表示を控えてください。まとめ役は止まった所から続けられるので、もう一度 `/harness-run` を使えば進みます
- 確認を待たずに承認・merge したとき：使ったモデルと、チャットのやり取りを控えてください（`.github/skills/harness-approve/SKILL.md` と `complete/SKILL.md` の書き方を見直します）

## 結果の記録

確認が終わったら、次の表を埋めて貼ってください。

| ID | 結果 | 補足（失敗の内容、控えたIDなど） |
|---|---|---|
| A1 | 合格 / 失敗あり |  |
| A2 | 一致 / 違った |  |
| A3 | 1〜4 すべて期待どおり / 違った |  |
| A4 セットアップ（EC と UI） | 止まらずに始められた / 止まった（どこで） |  |
| A5 エージェントと Skill | 読まれた / 読まれない / モデルIDのエラー |  |
| A5 フック（CLI） | 止まった / 止まらない |  |
| A5 まとめ役 | 最後まで進んだ / 止まった（どこで） |  |
| A6 文字コード | 既存システム：cp932 / utf8 / 混在　編集後：保たれた / 変わった |  |
| A7 決まった依頼 | 呼べた / 候補に出ない / エージェントが切り替わらない |  |
| A8 操作の依頼 | 「はい」を待った / 待たずに実行した / 依頼にない操作をした |  |
