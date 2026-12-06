# lint

静的解析（cppcheck）の設定と、独自ルールを置く場所です。ハーネスが最初から持つルール（L-001 など）はここに、案件で昇格させたルールは汎用ナレッジの `lint/rules/` に置きます（1案件＝1リポジトリなので、次の案件に引き継ぐため）。

| フォルダ | 内容 |
|---|---|
| `rules/` | 独自ルール（`L-xxx.yaml`、形式は `templates/lint-rule.yaml`）。汎用ナレッジの `lint/rules/` のルールも一緒に使われる |
| `tests/` | ルールごとの検出テスト（`L-xxx_bad.*`、`L-xxx_good.*`） |

## チェックの段階

| タイミング | 仕組み | 内容 | 対象範囲 |
|---|---|---|---|
| ① 編集の直後 | ハーネスのhook | 独自Lint | 変更したファイル |
| ② commitの前 | Gitのpre-commit hook | 独自Lint、NGワード | 変更した差分 |
| ③ 実装・統合・完了確認 | run-checks、統合スクリプト、check-complete | 独自Lint、cppcheck、ソースの形式（run-checks と完了確認） | タスク・統合した範囲・案件全体 |
| ④ レビュー | reviewer | 機械では判定できない観点 | diff |

独自ルールのチェックは `tools/lint/run-lint.ps1` にまとめ、①②③からは対象範囲を変えて呼び出します。

| 呼び出し元 | コマンド |
|---|---|
| ① 編集の直後 | `tools/hooks/post-tool-use.ps1` が `run-lint.ps1 -Scope Files` を実行 |
| ② commitの前 | `tools/githooks/pre-commit.ps1` が `run-lint.ps1 -Scope Staged` を実行 |
| ③ 実装・統合・完了確認 | `run-lint.ps1 -Scope Branch` / `-Scope Range` / `-Scope BeforeAfter` |

どの範囲でも、`02_変更後` のファイルは `01_変更前` から変わった行だけを見ます。コピーしただけの既存コードの違反は出ないので、ベースライン（既存の違反の記録）は使いません。`01_変更前` は常に対象外です。

`lint/exclude.txt` に書いたパス（前方一致）と `lint/tests/` は対象外です。

## 外部の静的解析

`tools/lint/run-static-analysis.ps1` が `lint/static-analysis.json` の設定でツールを実行し、**変更した行の警告だけ** を報告します。既存コードの警告はベースラインを作らずに対象外になります。

| ツール | 初期設定 | 内容 |
|---|---|---|
| `cppcheck` | 有効・必須 | ファイルごとに cppcheck を実行する。入っていなければ不合格になる（`"required": true`） |
| `clang-tidy` | 無効 | 使うときは `"enabled": true` にし、`command` を合わせる |

- ビルドはハーネスでは行わないため、コンパイラの警告は使わない
- `command` の `{file}` は対象ファイル、`{root}` はリポジトリのルートに置き換わる
- `"required": true` のツールが入っていなければエラー、それ以外は注意を出して飛ばす
- 変更が原因でも、変更していない行に出る警告（呼び出し側への影響など）は見逃すので、レビュー観点で補う

## ルールを追加するとき

1. `propose-knowledge` の「昇格の提案」で、ルール案と検出テスト案を出す
2. 人が提案を判定して承認する
3. `rules/` にルール、`tests/` に検出テスト（bad と good）を追加する
4. 検出テストが通ることを確認する（bad は検出され、good は検出されない）
   ```sh
   pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint/test-rules.ps1
   ```

パターンは正規表現で、シングルクォートで囲んで書きます。違反行かその直前の行に `lint-ignore L-xxx: 理由` と書くと抑制できます（理由は必須）。

## 抑制

- 違反行かその直前の行に `lint-ignore L-xxx: 理由` と書くと抑制できる（理由は必須。理由のない抑制は違反になる）
