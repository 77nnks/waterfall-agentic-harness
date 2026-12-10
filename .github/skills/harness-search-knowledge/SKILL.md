---
name: harness-search-knowledge
description: 汎用ナレッジ（G-。以前の案件のナレッジ F- も含む）から、モジュール・カテゴリ・キーワードで過去の指摘を検索する。設計の点検、タスク分解、レビューで過去指摘を確認するときに使う。
context: fork
user-invocable: false
---

# 過去指摘の検索

## 検索の対象

- 汎用ナレッジ：`.harness/config.json` の `sharedKnowledge` に書かれたフォルダの `findings/`（指摘ID `G-xxxx`）。承認した指摘はすべてここに入る
- 案件のナレッジ（以前の版）：`knowledge/findings/`（指摘ID `F-xxxx`）、`knowledge/cases/`（過去の改修事例）

## 検索のしかた

検索スクリプトを使ってください。案件と汎用の両方を検索します。

```sh
pwsh -NoProfile -ExecutionPolicy Bypass -File tools/search-knowledge.ps1 -Module 設定管理 -Keyword タイムアウト
pwsh -NoProfile -ExecutionPolicy Bypass -File tools/search-knowledge.ps1 -Category 例外・エラー処理
```

## 手動で検索する場合の手順

1. 対象のモジュール名で、frontmatterの `module` を検索する
2. 変更内容から考えられるカテゴリ（`knowledge/categories.md`）で、`category` を検索する
3. 変更内容のキーワード（関数名、処理の種類）で本文を検索する
4. 見つかった指摘の「チェック観点」を読み、今回の変更に関係するかを判断する

検索にはgrepを使ってください。例：

```sh
grep -l "module: 設定管理" knowledge/findings/*.md
grep -l "category: 例外・エラー処理" knowledge/findings/*.md
```

## 返す形式

```markdown
| 指摘ID | カテゴリ | チェック観点 | 今回との関係 |
|---|---|---|---|
| F-0123 | 例外・エラー処理 | 外部との通信や待機に、タイムアウトか中断の手段があるか | 設定サーバーとの通信を追加するため関係あり |
```

関係する指摘がなければ「該当なし」とし、何を検索したかを書いてください。

## 注意

- ナレッジがまだ少ない段階では、該当なしが多くなります。無理に関係づけないでください
- 件数が増えて表記の揺れが問題になったら、このSkillの検索部分を検索用のMCPサーバーに置き換えます
