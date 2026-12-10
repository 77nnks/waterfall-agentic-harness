---
name: harness-team-profile
description: 影響調査の前に、過去の案件の影響調査の記録とチームの担当範囲（自チーム・他チーム・対象外）を確かめる。また、過去の記録からチームの地図（担当範囲と機能の索引）の下書きを作る。影響調査とチームの地図の下書きを頼まれたときに使う。
user-invocable: false
---

# チームの担当範囲と過去の影響調査

既存システムには、いろいろなチームのソースが混ざっています。影響調査を自チームの範囲に絞り、過去の案件から学んだ範囲を使うための手順です。

## 置き場所（汎用ナレッジ。`.harness/config.json` の `sharedKnowledge`）

| ファイル | 中身 | 誰が書くか |
|---|---|---|
| `team/scope.json` | 担当範囲の地図（own：自チーム、others：他チームとその範囲、exclude：対象外） | planner が下書き → 人が `/harness-apply-knowledge` で反映 |
| `team/features.md` | 機能の索引（機能、キーワード、入口の関数・ファイル、関連ファイル、根拠の案件） | 同上 |
| `impact/<案件ID>.md` | 案件ごとの影響調査の記録（対象ファイルと結果：変更あり、変更なし（調べすぎ）、後から追加。他チームへの依頼。振り返り） | 完了確認で main に merge したときに自動で書かれる |

地図の内容は `.github/instructions/team.instructions.md` にも載っています（自動で作られる。編集しない）。

## 影響調査の手順

1. 設計書の各設計項目から、機能名・関数名・ファイル名のキーワードを拾う
2. 過去の記録を検索する
   ```sh
   pwsh -NoProfile -ExecutionPolicy Bypass -File tools/search-impact.ps1 -Keyword 設定読み込み,LoadConfig
   ```
   - 「変更あり」のファイル：今回も候補になる
   - 「変更なし（調べすぎ）」のファイル：一覧に入れる前に、本当に直すかを確かめる
   - 「後から追加」のファイル：前回見落としたもの。今回は最初から調べる
   - 機能の索引の「入口」：ソースを読み始める場所
3. 候補のファイルがどの範囲かを確かめる
   ```sh
   pwsh -NoProfile -ExecutionPolicy Bypass -File tools/search-impact.ps1 -File EC/src/config/loader.cpp
   ```
   - 自チームの範囲：調べて、直すなら一覧に「変更」で書く
   - 他チームの範囲：読むだけ。影響があれば「他チームへの依頼」に書く（一覧に「変更」で書くと tools/copy-sources.ps1 が止める）
   - 対象外：調べなくてよい
   - 地図にない：調べてよい。一覧に入れるときは理由をくわしく書く（地図を育てるため）
4. 設計書に他チームの承認が書かれているときだけ、種別を「範囲外の変更」にし、理由に誰の承認かを書く

## チームの地図の下書き（頼まれたとき）

1. 汎用ナレッジの `impact/` の記録をすべて読む（`tools/search-impact.ps1` をキーワードなしで実行すると、全件の表が出る）
2. 担当範囲の地図を `knowledge/inbox/team-scope-draft.json` に書く（形式は `templates/team-scope.json`）
   - own：「変更あり」が出たフォルダ。フォルダ単位（`システム名/フォルダ/**`）でまとめる
   - others：「他チームへの依頼」に出たフォルダと、そのチーム
   - exclude：外部ライブラリ、生成されたコードなど、どの案件でも直さないフォルダ
   - 根拠の弱いもの（1案件だけ）は入れない。迷ったら入れずに、人への報告に書く
3. 機能の索引を `knowledge/inbox/team-features-draft.md` に書く（形式は `templates/team-features.md`）。根拠に案件IDを書く
4. 人に、下書きの場所と、根拠の弱かったものを報告する。反映は、人が `/harness-apply-knowledge` で行う
