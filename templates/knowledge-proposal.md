---
proposal: KP-XXXX
source: <案件MDのファイル名、またはレビュー結果>
status: 判断待ち          # 判断待ち / 判断済み
---

# ナレッジ取り込みの提案：KP-XXXX

<!-- 「判定」と「コメント」は人が記入する。判定が1つでも空なら反映スクリプトは止まる -->
<!-- 「修正承認」にするときは、各欄を直接直してから判定を書く -->
<!-- 反映：pwsh -NoProfile -ExecutionPolicy Bypass -File tools/apply-knowledge.ps1 -Path knowledge/inbox/KP-XXXX.md -Commit -->

## 候補1
- 推奨: 承認              # 承認 / 統合（F-xxxx） / 却下
- 理由:
- カテゴリ:
- 対象:
- 混入工程:
- 発見工程:
- 重大度:
- 共有:                  # 汎用 / 客先固有
- 内容:
- 原因:
- 対策:
- チェック観点:
- 判定:                  # 承認 / 修正承認 / 却下
- コメント:              # 却下のときは理由が必須

## 候補2
- 推奨:
- 理由:
- 内容:
- 判定:
- コメント:

## 昇格の提案（該当する場合のみ）
- 対象カテゴリ:
- 既存の指摘: F-xxxx, F-xxxx, F-xxxx
- 提案:                  # レビュー観点に追加 / instructionsに追加 / Lintルール化
- Lintルール化の場合の検出テスト案:
  - bad:
  - good:
- 判定:
- コメント:
