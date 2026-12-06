// L-001 が検出してはいけないコード
void Good(HANDLE h)
{
    // タイムアウトあり
    DWORD r = WaitForSingleObject(h, 5000);
    // lint-ignore L-001: 終了イベントを待つだけで、別スレッドから必ずシグナルされる
    WaitForSingleObject(h, INFINITE);
}
