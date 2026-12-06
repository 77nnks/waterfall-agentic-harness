---
project: P-SAMPLE
design: docs/design/sample-design.html
---

# 対象ファイル：設定読み込みの改修（サンプル）

| ファイル | 種別 | 設計項目 | 理由 |
|---|---|---|---|
| EC/src/config/loader.cpp | 変更 | DD-001, DD-002 | 設定読み込みにタイムアウトを追加する |
| EC/src/app/main.cpp | 変更 | DD-002 | 呼び出し元でタイムアウトを処理する |
| EC/src/config/log.cpp | 追加 | DD-003, DD-004 | 読み込み結果とバージョンのログを出す |

## 調べたが対象外にしたもの
- EC/src/config/loader.h：関数の宣言は変えないため
