---
description: 実行できるタスクの worktree を作り、実装を始める
agent: planner
---
工程: start-wave

案件 ${input:project:案件ID（例：P-2026-07）} で、実装を始めてください。

1. tools/check-tasks.ps1 -Path tasks/${input:project}.md がエラーなしで通ることを確かめる。通らなければ止まって報告する
2. tools/schedule-tasks.ps1 -Path tasks/${input:project}.md -CreateWorktrees を実行する
3. 作った worktree のフォルダとタスクIDを一覧で報告する。人は、各フォルダを VS Code で開き、implementer に implement の依頼（/implement）をする
