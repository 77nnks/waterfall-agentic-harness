# 機能の索引

<!-- planner が過去の影響調査の記録（汎用ナレッジの impact/）から下書きし、人が Copilot Chat の /harness-apply-knowledge で反映する -->
<!-- 1行に1機能。入口は、影響調査で最初に読む関数やファイル。根拠は、元になった案件ID -->

| 機能 | キーワード | 入口（関数・ファイル） | 関連ファイル | 根拠 |
|---|---|---|---|---|
| 設定の読み込み | 設定, config, タイムアウト | EC/src/config/loader.cpp の LoadConfig | EC/src/app/main.cpp（呼び出し元） | P-2026-07 |
