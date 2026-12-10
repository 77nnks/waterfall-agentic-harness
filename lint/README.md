# lint

独自ルールを置く場所です。静的解析（cppcheck など）はハーネスでは行いません（既存の仕組みで別に実行します）。チェックはどれも注意を出すだけで、作業を止めません。ハーネスが最初から持つルール（L-001 など）はここに、案件で昇格させたルールは汎用ナレッジの `lint/rules/` に置きます（1案件＝1リポジトリなので、次の案件に引き継ぐため）。

| フォルダ | 内容 |
|---|---|
| `rules/` | 独自ルール（`L-xxx.yaml`、形式は `templates/lint-rule.yaml`）。汎用ナレッジの `lint/rules/` のルールも一緒に使われる |
| `tests/` | ルールごとの検出テスト（`L-xxx_bad.*`、`L-xxx_good.*`） |

## チェックの段階

| タイミング | 仕組み | 内容 | 対象範囲 |
|---|---|---|---|
| ① 編集の直後 | ハーネスのhook | 独自Lint | 変更したファイル |
| ② commitの前 | Gitのpre-commit hook | 独自Lint（注意だけ） | 変更した差分 |
| ③ 実装・統合・完了確認 | run-checks、統合スクリプト、check-complete | 独自Lint、ソースの形式（注意だけ。run-checks と完了確認） | タスク・統合した範囲・案件全体 |
| ④ レビュー | reviewer | 機械では判定できない観点 | diff |

独自ルールのチェックは `tools/lint/run-lint.ps1` にまとめ、①②③からは対象範囲を変えて呼び出します。

| 呼び出し元 | コマンド |
|---|---|
| ① 編集の直後 | `tools/hooks/post-tool-use.ps1` が `run-lint.ps1 -Scope Files` を実行 |
| ② commitの前 | `tools/githooks/pre-commit.ps1` が `run-lint.ps1 -Scope Staged` を実行 |
| ③ 実装・統合・完了確認 | `run-lint.ps1 -Scope Branch` / `-Scope Range` / `-Scope BeforeAfter` |

どの範囲でも、`02_変更後` のファイルは `01_変更前` から変わった行だけを見ます。コピーしただけの既存コードの違反は出ないので、ベースライン（既存の違反の記録）は使いません。`01_変更前` は常に対象外です。

`lint/exclude.txt` に書いたパス（前方一致）と `lint/tests/` は対象外です。

## 修正コメントの形（識別子）

ハーネスでは修正コメントの形を決めません。現場で「`// [ADD] 日付 案件ID 名前 START`」のような決まりがあり、機械で確かめたいときは、ほかのルールと同じく `rules/` にルールを足します。ルールは1行ずつに当てる正規表現なので、確かめられるのは「識別子の行の形」までです（START〜END で囲まれているかは見ません）。

```yaml
# 例：修正コメントの識別子の形（現場の決まりに合わせて書き換える）
id: L-003
from: 現場の決まり
severity: warning
lang: cpp
pattern: '//\s*\[(?!(ADD|MOD|DEL)\]\s+\d{4}/\d{2}/\d{2}\s+\S+\s+\S+\s+(START|END)\s*$)[A-Z]+\]'
message: 修正コメントの形が決まりと違う。// [ADD|MOD|DEL] yyyy/MM/dd 案件ID 名前 START|END にすること
scope: new-code-only
```

## ルールを追加するとき

1. `harness-propose-knowledge` の「昇格の提案」で、ルール案と検出テスト案を出す
2. 人が提案を判定して承認する
3. `rules/` にルール、`tests/` に検出テスト（bad と good）を追加する
4. 検出テストが通ることを確認する（bad は検出され、good は検出されない）
   ```sh
   pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint/test-rules.ps1
   ```

パターンは正規表現で、シングルクォートで囲んで書きます。違反行かその直前の行に `lint-ignore L-xxx: 理由` と書くと抑制できます（理由は必須）。

## 抑制

- 違反行かその直前の行に `lint-ignore L-xxx: 理由` と書くと抑制できる（理由は必須。理由のない抑制は違反になる）
