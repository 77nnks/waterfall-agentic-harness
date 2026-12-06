// L-002 が検出してはいけないコード
class Good
{
    void Run()
    {
        try { Load(); } catch (Exception ex) { Log.Error(ex); }
        try { Load(); } catch (IOException) { throw; }
    }
}
