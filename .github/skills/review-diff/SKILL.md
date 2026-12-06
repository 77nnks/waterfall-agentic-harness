---
name: review-diff
description: 実装済みタスクのdiffを、受け入れ条件・過去指摘のチェック観点・既存コードとの整合でレビューする。コードレビューを依頼されたときに使う。
context: fork
---

# diffのレビュー

単体テストがないので、レビューが合否判定の最後の段階です。

## 手順

1. 対象タスクを `tasks/` から読み、受け入れ条件と「参照した過去指摘」を確認する
2. タスクのブランチのdiffを読む（修正は `02_変更後/` にある。元のファイルは `01_変更前/` にある）
3. 「参照した過去指摘」の各指摘を `knowledge/findings/` から読み、チェック観点を確認する
4. 次の観点でレビューする
5. 機械チェックを実行し、結果を確認する
   ```sh
   pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint/run-lint.ps1 -Scope Branch -BaseRef release/<案件ID>
   pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint/run-static-analysis.ps1 -Scope Branch -BaseRef release/<案件ID>
   pwsh -NoProfile -ExecutionPolicy Bypass -File tools/lint/check-source.ps1 -Scope Branch -BaseRef release/<案件ID>
   ```
   （タスクの worktree で実行する。静的解析は変更した行の警告だけが出るので、変更が呼び出し側に与える影響は観点「範囲」「異常系」で確認する）
6. 結果を `templates/review.md` の形式で `tasks/reviews/<タスクID>.md` に書く（統合ブランチ release/<案件ID> の作業ツリーに置く）

## レビューの観点

| 観点 | 確認すること |
|---|---|
| 受け入れ条件 | タスクの受け入れ条件をすべて満たしているか |
| 過去指摘 | 参照した過去指摘のチェック観点をすべて満たしているか |
| 範囲 | 「修正するファイル」以外を変更していないか。受け入れ条件にない変更をしていないか |
| 既存との整合 | 既存のスタイル、排他制御、エラー処理の方式に合っているか |
| 異常系 | エラー時、タイムアウト時、境界値で正しく動くか |
| 設計との差異 | 設計書（設計項目ID）の内容と実装が一致しているか |
| コンパイルの整合 | ハーネスはビルドしないので、コンパイルが通るかをレビューで確かめる。言語の版（C++17 まで、C# 7.3 まで）を超える構文や API を使っていないかも確かめる（`.github/instructions/cpp.instructions.md`、`csharp.instructions.md`）。使っている型・関数・定数が宣言されているか、必要な include（C#は using）があるか、呼び出しのシグネチャ（引数の数と型、戻り値）が宣言と合っているか、変更した関数の呼び出し元が変更後のシグネチャに合っているか。宣言や呼び出し元は、既存システムのソース全体（`.harness/config.json` の `systems`）で確かめる |

判定は frontmatter の `判定:` に書きます。「合格」のものだけが `tools/integrate-tasks.ps1` で統合されます。

## 書く内容（抜粋）

```markdown
---
task: T-001
判定: 合格        # 合格 / 差し戻し / 人に確認
---

### 指摘
| # | ファイル:行 | 観点 | 内容 | 期待する状態 |
|---|---|---|---|---|

### チェック観点の確認
- [x] F-0123：外部との通信や待機に、タイムアウトか中断の手段があるか

### ナレッジ候補
（再発しそうな問題があれば。なければ「なし」）
```
