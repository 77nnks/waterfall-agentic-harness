---
description: 承認済みの設計項目の影響調査をし、対象ファイルを 01_変更前・02_変更後 にコピーする
agent: planner
---
工程: impact

案件 ${input:project:案件ID（例：P-2026-07）} の影響調査をしてください。

1. tasks/${input:project}.md の frontmatter の design にある設計書について、tools/check-design.ps1 -Path <設計書> -AsJson を実行し、items の approval を確かめる。対象は「承認済み」の詳細設計（DD-）のうち、tasks/${input:project}-files.md にまだIDが出てこない項目だけ。対象がなければ、2 と 3 は飛ばす
2. team-profile Skill の手順で、過去の影響調査の記録とチームの担当範囲を確かめる（tools/search-impact.ps1）
3. 既存システムのソース（.harness/config.json の systems。読むだけで編集しない）から、対象の設計項目で修正が必要なファイルと影響を受けるファイルを調べ、tasks/${input:project}-files.md に追記する（形式は templates/target-files.md、ファイルは「システム名/元の相対パス」）
   - 直さないが調べたファイルは「調べたが対象外にしたもの」、他チームの範囲は「他チームへの依頼」に書く
   - 対象の設計項目は、表かこれらの節のどこかに必ずIDを書く
4. tools/copy-sources.ps1 -Path tasks/${input:project}-files.md を実行し、出た注意のうち一覧の誤りを直す（範囲外・未承認の注意は、意図どおりならそのままでよい）
5. tools/save-step.ps1 -Project ${input:project} -Step impact を実行する
