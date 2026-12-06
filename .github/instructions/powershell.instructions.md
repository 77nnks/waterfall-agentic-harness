---
applyTo: "**/*.ps1,**/*.psm1"
---

# PowerShell スクリプトのルール（ハーネスの保守）

ハーネスのスクリプトは、PowerShell 7（`pwsh`）が正式な実行環境ですが、Git のフックは PowerShell 7 がない PC では Windows PowerShell 5.1 で動きます。5.1 でも動く書き方にしてください。

- `??`、`?.`、三項演算子（`a ? b : c`）、`&&`、`||`、`ConvertFrom-Json -AsHashtable` は使わない。`$(if (…) { … } else { … })` で書く
- `.ps1`・`.psm1` は UTF-8（BOM 付き）、改行は CRLF で保存する（5.1 が日本語を正しく読むため。`.gitattributes` でも CRLF にしている）
- スクリプトが読み書きするファイルは、`tools/lib/Harness.psm1` の `Read-Utf8File` / `Write-Utf8File`（UTF-8、BOM なし）を使う。既存システムのソースを読むときは `Read-SourceText`（Shift_JIS も読める）を使う
- 5.1 の `ConvertFrom-Json` は配列を1つのオブジェクトとして返すことがあるので、`foreach` で展開する
- 変数名は大文字小文字を区別しないので、パラメーター（`$Files`）と同じ名前のローカル変数（`$files`）を作らない
- 配列を返す関数を `@(…)` で包むと二重になることがある。返り値をそのまま使うか、`foreach` で集める
- git の出力のパスは `core.quotepath=false` で読む（`Harness.psm1` を読み込むと設定される）
- 変更したら `tests/run-tests.ps1` を実行し、テストを足す
- フック（`tools/hooks/`、`tools/githooks/`）は、エージェントからは変更できない（人が変更する）
