---
name: harness-step-implement
description: 【1工程ずつ】タスクの worktree で1タスクを実装する（/harness-run なら自動）
disable-model-invocation: true
---
この依頼は **implementer** エージェントが行います。今のエージェントが implementer でなければ、implementer をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。任されたエージェントは人に質問しません（サブエージェントからの質問は人に届かないため）。人の判断や値が要るときは「人に聞くこと」としてまとめて返して終え、メインのエージェントが人に聞いてから、もう一度任せます。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か implementer に切り替えて、もう一度 /harness-step-implement を使ってください」と伝えます。

`<案件ID>` などの値は、依頼に書かれていればそれを使います。書かれていなければ、案件IDは tasks/ の案件（`*.md`）が1つならそれを、いくつかあれば人に聞きます。タスクIDは、タスクの worktree なら `.harness/current-task.json` のものを使います。ほかの値は、まとめて1回で人に聞きます。

工程: implement

タスク <タスクID> を実装してください。この作業フォルダは、そのタスクの worktree（ブランチ task/<タスクID>）です。

1. .harness/current-task.json を読み、git worktree list の最初の行が示す統合ブランチの作業フォルダで tasksFile の <タスクID> を読む。worktree 内のタスク定義は作成時の版なので、受け入れ条件は統合側の定義を使う。taskId が違うか、統合側でタスクが「実装中」でなければ、理由を報告して止まる
2. 統合ブランチの作業フォルダ（git worktree list の最初の行）に tasks/reviews/<タスクID>.md があり、判定が「差し戻し」なら、その指摘を直す。なければ、タスクの受け入れ条件を満たすように実装する
3. current-task.json の files が最新の「修正するファイル」と一致することを確かめ、その範囲を修正する。一致しなければ、設計変更の見直しが必要なことを報告する。harness-check-and-retry Skill の手順で tools/run-checks.ps1 を実行し、合格するまで直す
4. 合格したら、件名を「[<タスクID>] <内容>」、本文に「Refs: <設計項目ID>」として commit する
5. 3回直しても合格しなければ、tasks/escalations/<タスクID>.md にエスカレーション票を書いて止まる
6. tools/save-step.ps1 -Task <タスクID> -Step implement を実行する
