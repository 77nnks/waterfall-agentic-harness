---
description: 案件MDから、ナレッジの取り込みを提案する（案件の後でまとめて）
agent: planner
---
工程: knowledge

案件 ${input:project:案件ID（例：P-2026-07）} のナレッジの取り込みを提案してください。

1. propose-knowledge Skill の手順で、knowledge/projects/${input:project}.md から提案を作り、knowledge/inbox/ に置く
2. tools/save-step.ps1 -Project ${input:project} -Step knowledge を実行し、提案の場所と候補の数を報告する。判定と反映（tools/apply-knowledge.ps1）は人が行う
