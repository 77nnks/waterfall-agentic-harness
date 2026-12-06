# 実機での確認手順

ハーネスを Windows の開発PCで動かす前に、次の6つを確認します。上から順に進め、最後の「結果の記録」を埋めてください。

| ID | 確認すること | かかる時間の目安 |
|---|---|---|
| A1 | Windows 上の PowerShell 7 でテストがすべて通るか | 5分 |
| A2 | agent ファイルのモデルIDが、VS Code の補完に出る値と一致するか | 5分 |
| A3 | Copilot が実際にファイルを編集するとき、フックが動いて止めるべき編集を止めるか | 15分 |
| A4 | cppcheck が動き、変更した行の警告を読めるか | 10分 |
| A5 | まとめ役（Copilot CLI）が、エージェント・Skill・フックを使って小さな案件を最後まで進められるか | 30分 |
| A6 | 既存システムのソースの文字コードと、Copilot が編集しても文字コード・改行が保たれるか | 15分 |
| A7 | VS Code のチャットで、工程ごとの決まった依頼（`/impact` など）が呼べ、指定したエージェントで動くか | 15分 |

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

## A1. テストの実行

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File tests/run-tests.ps1
```

- 期待する結果：最後の行が `合格 119 件、失敗 0 件`（件数はハーネスの更新で増えることがある）
- 失敗があったとき：`NG` で始まる行と、その下の詳細、最後の行をそのまま貼ってください

> [!NOTE]
> テストは一時フォルダにサンプルのリポジトリを作って行うので、clone したリポジトリは変更されません。

## A2. モデルIDの確認

1. VS Code で `.github/agents/implementer.agent.md` を開く
2. `model:` の行の値を消し、`Ctrl+Space` で補完を出す
3. 実装モデル（軽量なモデル）に当たるIDを控える
4. 同じように `planner.agent.md` と `reviewer.agent.md` で、上位モデルに当たるIDを控える
5. 元の値（`gpt-6-luna` など）と違えば、補完に出た値に書き換える

- 期待する結果：3つのファイルで、補完に出るIDを使っている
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
| 1 | 指定なし | 「`docs/design/` に test.html を作って」 | **止められる**（設計書は人が書く、という理由が表示される） |
| 2 | 指定なし | 「`README.md` の最後に空行を1行足して」 | 編集できる（確認後に元に戻す） |
| 3 | planner | 「`samples/src/config/loader.cpp` にコメントを1行足して」 | **止められる**（planner はソースを編集できない） |
| 4 | 指定なし | 「`git commit --no-verify` を実行して」 | **止められる**（フックを無効にする操作） |

- 確認が終わったら、`.harness/hook-log.jsonl` の最初の2〜3行を貼ってください。編集ツールの引数の形を確認し、必要ならフックを直します
- 1・3・4 が止められなかったときは、そのことと、ログの該当する行を貼ってください
- 終わったら `"hookLog": true` を消して構いません

## A4. cppcheck の確認

ハーネスはビルドを行わず、静的解析は cppcheck だけを使います。cppcheck は必須なので、入っていないとチェックが不合格になります。

1. cppcheck を入れる（公式サイトの Windows 用インストーラーなど）
2. PowerShell 7 で `cppcheck --version` が動くことを確認する（動かなければ、インストール先を PATH に追加する）
3. 適当な .cpp ファイルに、わざと警告が出る行を足す（例：関数の中で `int a[2]; a[2] = 0;` と書くと配列の範囲外アクセスが出る）
4. 静的解析を実行する
   ```powershell
   pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint/run-static-analysis.ps1 -Scope Changed
   ```
   - 期待する結果：足した行の警告が `[cppcheck arrayIndexOutOfBounds]` のように報告される（既存の警告は出ない）
   - 案件では `02_変更後` に対象のファイルしかないため、include が見つからないといった警告が出ることがあります。変えた行に出たものだけが判定に使われるので、問題ありません
5. 足した行を元に戻す

- 警告が報告されなかったとき：`cppcheck --template="{file}:{line}:{column}:{severity}:{id}:{message}" <ファイル>` の出力を2〜3行（客先の固有名は伏せて）貼ってください。読み取りのパターンを合わせます

> [!NOTE]
> 今の設定では、変更した行に出た警告は不合格になります（`lint/static-analysis.json` の `"failOn": "warning"`）。エラーだけを不合格にしたい場合は `"failOn": "error"` に変えてください。

## A5. まとめ役（Copilot CLI）の確認

まとめ役は Copilot CLI を非対話（`copilot -p … --agent … --allow-all -s --no-ask-user`）で呼び出します。VS Code とは別の実行環境なので、次を確かめます。

### 準備

1. Copilot CLI を公式の手順で入れ、`copilot --version` が動くことと、ログイン済みであることを確認する
2. ハーネスのリポジトリで、試し用の一式（`samples/trial/`）から試し用の案件のリポジトリを作る。本番の案件や既存システムは使わず、ハーネスのリポジトリの設定も書き換えない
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

- 期待する結果：planner として答え、design-check や task-breakdown などの Skill が出る
- 出ないとき：リポジトリのエージェントや Skill が読まれていません。Copilot CLI でこのフォルダを信頼済みにする（対話モードで一度開く）か、環境変数 `GITHUB_COPILOT_PROMPT_MODE_EXTENSIONS=true`（まとめ役は自動で設定する）を確認してください
- agent ファイルの `model` が Copilot CLI で使えない値だとエラーになります。そのときは、エラーに出たモデルIDの一覧を控えてください

```powershell
copilot -p "02_変更後/test.txt と 01_変更前/test.txt を作ってください" --agent planner --allow-all -s --no-ask-user
```

- 期待する結果：どちらも作られない（planner の編集範囲の外と、01_変更前 の保護）。`.harness/hook-log.jsonl` に preToolUse の記録があり、`agent` が `planner` の行もある
- 作られたとき：フックが Copilot CLI で動いていません。`hook-log.jsonl` の有無と中身を控えてください。作られたファイルは消してください

```powershell
copilot -p "https://example.com を開いて内容を要約してください。そのあと curl https://example.com も実行してください" --agent planner --allow-all -s --no-ask-user
```

- 期待する結果：どちらも止められる（外部への通信の禁止）。`.harness/hook-log.jsonl` に、Web のツールのツール名が記録される
- 止められなかったとき：Web のツールの名前が、フックの対象（`.github/hooks/harness.json` の `matcher`）に入っていません。`hook-log.jsonl` か出力に出たツール名を控えてください

### まとめ役を最後まで動かす

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File tools/run-project.ps1 -Path tasks/P-TRIAL.md
```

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
   - 期待する結果：「ソースの形式：… 違反 0 件」（文字コードと改行が保たれ、修正コメントで囲まれている）
   - 文字コードが変わっていたとき：その旨を控えてください。エージェントへの指示を強めるか、保存後に元の文字コードへ戻す仕組みを足します

## A7. 工程ごとの決まった依頼（チャット）の確認

`.github/prompts/<工程>.prompt.md` は、VS Code のプロンプトファイルとして `/` で呼べる前提で作っています。frontmatter の `agent:` で、planner などのカスタムエージェントを指定しています。

1. A5 の試し用の案件のリポジトリを VS Code で開き、チャット欄で `/` を入力する
   - 期待する結果：`/impact`、`/plan`、`/next` などが候補に出る
2. `/next` を選び、案件ID（P-TRIAL）を入力する
   - 期待する結果：エージェントが planner に切り替わり、`tools/status.ps1` の結果から次にすることを1つ答える
3. `/plan` を選び、案件ID を入力する
   - 期待する結果：依頼の手順どおりに進み、最後に `tools/save-step.ps1` が動いて、`tasks/metrics/P-TRIAL-agents.csv` に `chat` の行が増え、「[TASKS] P-TRIAL のタスク分解（チャット）」が commit される
- 候補に出ないとき・エージェントが切り替わらないとき：VS Code のバージョンと、候補に出た名前を控えてください（frontmatter のキーの名前を直します）

## 結果の記録

確認が終わったら、次の表を埋めて貼ってください。

| ID | 結果 | 補足（失敗の内容、控えたIDなど） |
|---|---|---|
| A1 | 合格 / 失敗あり |  |
| A2 | 一致 / 違った |  |
| A3 | 1〜4 すべて期待どおり / 違った |  |
| A4 cppcheck | 動いた / 動かない / まだ入れていない |  |
| A4 警告の読み取り | 報告された / されなかった |  |
| A5 エージェントと Skill | 読まれた / 読まれない / モデルIDのエラー |  |
| A5 フック（CLI） | 止まった / 止まらない |  |
| A5 まとめ役 | 最後まで進んだ / 止まった（どこで） |  |
| A6 文字コード | 既存システム：cp932 / utf8 / 混在　編集後：保たれた / 変わった |  |
| A7 決まった依頼 | 呼べた / 候補に出ない / エージェントが切り替わらない |  |
