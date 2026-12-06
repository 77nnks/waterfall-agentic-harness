---
description: 実装したタスクの差分をレビューし、判定を書く
agent: reviewer
---
工程: review

タスク ${input:task:タスクID（例：T-001）} をレビューしてください。この作業フォルダは、統合ブランチ release/<案件ID> です。

1. review-diff Skill の手順で、ブランチ task/${input:task} を統合ブランチと比べる（git diff <統合ブランチ>...task/${input:task}）
2. tasks/<案件ID>.md の ${input:task} の受け入れ条件と、レビュー観点（過去の指摘を含む）で判定する。ビルドはしないので、型・include・シグネチャ・呼び出し元の整合も確かめる
3. 判定は 合格 / 差し戻し / 人に確認 のどれか。次のときは「差し戻し」ではなく「人に確認」にする（implementer では直せず、差し戻しを繰り返すだけになるため）
   - 直すのに、タスクの「修正するファイル」以外の変更、設計書の変更、タスクの受け入れ条件の変更が要る
   - 前回のレビュー結果（tasks/reviews/${input:task}.md）が「差し戻し」で、その「差し戻しの回数」が 2 以上（今回も差し戻すと3回目になる）
4. 結果を tasks/reviews/${input:task}.md に templates/review.md の形式で書く（上書きする）。差し戻しのときは「差し戻しの回数」を、前回が差し戻しなら前回の数＋1、そうでなければ 1 にする
5. tools/save-step.ps1 -Task ${input:task} -Step review を実行する
