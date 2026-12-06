// 試し用：起動処理（改修前）
#include <windows.h>
#include "../config/loader.h"

int main()
{
    HANDLE ready = CreateEvent(NULL, TRUE, FALSE, NULL);
    LoadConfig(ready);
    CloseHandle(ready);
    return 0;
}
