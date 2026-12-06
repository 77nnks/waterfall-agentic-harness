// L-001 が検出しなければならないコード
void Bad(HANDLE h, HANDLE hs[2])
{
    WaitForSingleObject(h, INFINITE);
    WaitForMultipleObjects(2, hs, FALSE, INFINITE);
}
