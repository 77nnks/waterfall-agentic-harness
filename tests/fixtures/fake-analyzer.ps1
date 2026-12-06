# テスト用の静的解析ツールの代わり：FAKE_WARN を含む行ごとに、clang-tidy と同じ形式の警告を出す
param([string]$File)
$lines = [System.IO.File]::ReadAllLines($File)
for ($i = 0; $i -lt $lines.Length; $i++) {
    if ($lines[$i] -match 'FAKE_WARN') { Write-Output ("{0}:{1}:1: warning: fake warning [fake-check]" -f $File, ($i + 1)) }
}
