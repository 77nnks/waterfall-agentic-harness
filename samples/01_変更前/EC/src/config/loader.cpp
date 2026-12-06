// サンプル：設定読み込み（改修前）
#include <windows.h>
#include "loader.h"

int LoadConfig(HANDLE ready)
{
    // 設定サーバーからの応答を待つ
    WaitForSingleObject(ready, INFINITE);
    return 0;
}
