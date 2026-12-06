---
description: 設計書を点検する（設計の承認の前）
agent: planner
---
工程: design-review

案件 ${input:project:案件ID（例：P-2026-07）} の設計書を点検してください。

1. tasks/${input:project}.md の frontmatter の design にある設計書を、design-check Skill の手順で点検する（過去の指摘も search-knowledge Skill で検索する）
2. tools/check-design.ps1 -Path <設計書> の結果も合わせて、指摘を一覧で報告する（設計書は書き換えない）
3. 点検の結果は報告するだけで、記録や commit はしない
