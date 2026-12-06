---
description: タスクの worktree で、1タスクを実装する（差し戻しの修正も同じ）
agent: implementer
---
工程: implement

タスク ${input:task:タスクID（例：T-001）} を実装してください。この作業フォルダは、そのタスクの worktree（ブランチ task/${input:task}）です。

1. .harness/current-task.json と、その tasksFile の ${input:task} を読む。taskId が ${input:task} でなければ、止まって報告する
2. 統合ブランチの作業フォルダ（git worktree list の最初の行）に tasks/reviews/${input:task}.md があり、判定が「差し戻し」なら、その指摘を直す。なければ、タスクの受け入れ条件を満たすように実装する
3. 修正するのは current-task.json の files だけ。check-and-retry Skill の手順で tools/run-checks.ps1 を実行し、合格するまで直す
4. 合格したら、件名を「[${input:task}] <内容>」、本文に「Refs: <設計項目ID>」として commit する
5. 3回直しても合格しなければ、tasks/escalations/${input:task}.md にエスカレーション票を書いて止まる
6. tools/save-step.ps1 -Task ${input:task} -Step implement を実行する
