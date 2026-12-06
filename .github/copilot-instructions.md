# リポジトリ全体のルール

このリポジトリは、ウォーターフォールで進める既存システム改修のためのものです。エージェントの役割とルールは `AGENTS.md` に従ってください。

## 静的チェック

独自Lintと静的解析は、次の1つのコマンドでまとめて実行します（タスクの worktree で実行する）。ビルドはハーネスでは行いません。

```sh
pwsh -NoProfile -ExecutionPolicy Bypass -File tools/run-checks.ps1
```

- 静的解析は `lint/static-analysis.json` で設定する。cppcheck の警告のうち、**変更した行のものだけ** が報告される
- ソースの形式（文字コード・改行・修正コメント）は `tools/lint/check-source.ps1` で確認される
- 個別に実行するときは `tools/lint/run-lint.ps1`、`tools/lint/run-static-analysis.ps1` を使う

## 既存コードの扱い

- 修正は `02_変更後/` で行います。Lint と静的解析は `01_変更前/` から **変わった行だけ** を見るので、既存コードの違反は直さないでください
- 依頼されていない既存コードのリファクタリングはしないでください
- 既存のI/F（関数のシグネチャ、データ構造、ファイル形式）を変えるときは、必ずタスクに明記されている場合に限ります
- **ファイルの文字コードと改行コードを変えないでください。** 既存システムのソースは Shift_JIS（CP932）や CRLF のことがあります。編集したあと `tools/run-checks.ps1` が、`01_変更前/` と比べて変わっていないかを確認します
- C/C++ の `.c`・`.cpp` の修正箇所は、`lint/change-marker.json` の書式の修正コメントで囲みます（詳しくは `.github/instructions/cpp.instructions.md`）

## 用語

| 用語 | 意味 |
|---|---|
| 設計項目ID | 設計書HTMLの `id` 属性（例：`BD-012`、`DD-031`） |
| タスクID | `tasks/` のタスク番号（例：`T-001`） |
| 指摘ID | 汎用ナレッジ（`.harness/config.json` の `sharedKnowledge`）の `findings/` の指摘番号（例：`G-0123`）。以前の版の案件の指摘は `F-0123` |
