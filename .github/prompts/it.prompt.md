---
description: 承認済みの設計項目の結合テスト項目を作る
agent: planner
---
工程: it

案件 ${input:project:案件ID（例：P-2026-07）} の結合テストの項目を作ってください。

1. task-breakdown Skill の「結合テスト項目」の手順で、承認済みの詳細設計のうち、tasks/${input:project}-it.md にまだ項目がないものの項目を追記する（形式は templates/integration-test.md）
2. tools/check-it.ps1 -Path tasks/${input:project}-it.md がエラーなしで通ったら、frontmatter の status を「作成済み」にする
3. tools/save-step.ps1 -Project ${input:project} -Step it を実行する
