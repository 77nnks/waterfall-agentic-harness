---
name: harness-step-impact
description: 【1工程ずつ】影響調査をし、対象ファイルを 01_変更前・02_変更後 にコピーする（/harness-run なら自動）
disable-model-invocation: true
---
この依頼は **planner** エージェントが行います。今のエージェントが planner でなければ、planner をサブエージェントとして呼び出し、この依頼の手順をそのまま任せてください（自分では進めない）。任されたエージェントは人に質問しません（サブエージェントからの質問は人に届かないため）。人の判断や値が要るときは「人に聞くこと」としてまとめて返して終え、メインのエージェントが人に聞いてから、もう一度任せます。サブエージェントを呼べないとき（今のエージェントにその道具がないなど）は、何も進めずに「チャットの Agent を既定の Agent か planner に切り替えて、もう一度 /harness-step-impact を使ってください」と伝えます。

`<案件ID>` などの値は、依頼に書かれていればそれを使います。書かれていなければ、案件IDは tasks/ の案件（`*.md`）が1つならそれを、いくつかあれば人に聞きます。タスクIDは、タスクの worktree なら `.harness/current-task.json` のものを使います。ほかの値は、まとめて1回で人に聞きます。

工程: impact

案件 <案件ID> の影響調査をしてください。

1. tasks/<案件ID>.md の frontmatter の design にある設計書について、tools/check-design.ps1 -Path <設計書> -AsJson を実行し、items の approval を確かめる。対象は「承認済み」の詳細設計（DD-）のうち、tasks/<案件ID>-files.md にまだIDが出てこない項目だけ。対象がなければ、2 と 3 は飛ばす
2. harness-team-profile Skill の手順で、過去の影響調査の記録とチームの担当範囲を確かめる（tools/search-impact.ps1）
3. 既存システムのソース（.harness/config.json の systems。読むだけで編集しない）から、対象の設計項目で修正が必要なファイルと影響を受けるファイルを調べ、tasks/<案件ID>-files.md に追記する（形式は templates/target-files.md、ファイルは「システム名/元の相対パス」）
   - 直さないが調べたファイルは「調べたが対象外にしたもの」、他チームの範囲は「他チームへの依頼」に書く
   - 対象の設計項目は、表かこれらの節のどこかに必ずIDを書く
4. tools/copy-sources.ps1 -Path tasks/<案件ID>-files.md を実行し、出た注意のうち一覧の誤りを直す（範囲外・未承認の注意は、意図どおりならそのままでよい）
5. tools/save-step.ps1 -Project <案件ID> -Step impact を実行する
