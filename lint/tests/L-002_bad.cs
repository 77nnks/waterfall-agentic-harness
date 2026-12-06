// L-002 が検出しなければならないコード
class Bad
{
    void Run()
    {
        try { Load(); } catch (Exception) { }
        try { Load(); } catch { }
    }
}
