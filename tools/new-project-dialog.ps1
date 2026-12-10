<#
.SYNOPSIS
  案件を作る入力画面（Windows）。案件ID・案件名・作る場所と、この案件でベースにする既存システム（名前・場所・言語）を
  1つの画面で入れ、tools/new-project.ps1 で案件のリポジトリを作る。
.DESCRIPTION
  人は Copilot Chat の /harness-new-project で使う（operator がハーネスのリポジトリで実行する）。画面を閉じるまで待つ。
  既存システムの場所は案件ごとに違うので、案件を作るたびにここで指定する（初期セットアップでは扱わない）。
  前回の作る場所と、既存システムの名前・言語を覚えておき、次の画面に最初から入れる（場所は毎回選ぶ）。
  覚えておく場所は、ハーネスのリポジトリの .harness/config.json の projectDefaults。

  -ValuesFile を付けると画面を出さず、JSON の値で作る（チャットで答えた値と、テストに使う）
    { "id": "P-2026-07", "name": "設定読み込みの改修", "dir": "C:/dev/projects",
      "systems": [ { "name": "EC", "path": "C:/src/EC_v3.2", "lang": "cpp" }, { "name": "UI", "path": "D:/repos/ui_v3.2", "lang": "csharp" } ] }

  終了コード：0 作った ／ 3 キャンセルした ／ 2 画面を出せない（チャットで答えてもらう） ／ 1 作れなかった
#>
[CmdletBinding()]
param(
    [string]$Root,
    [string]$ValuesFile
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
if (-not $Root) { $Root = Get-RepoRoot }
$langs = @('cpp', 'c', 'csharp', 'other')

function Get-Defaults {
    $cfg = Get-HarnessConfig $Root
    $dir = ''; $sys = @()
    if ($cfg.projectDefaults) {
        $dir = [string]$cfg.projectDefaults.dir
        foreach ($s in @($cfg.projectDefaults.systems)) { if ($s -and $s.name) { $sys += [pscustomobject]@{ name = [string]$s.name; lang = [string]$s.lang } } }
    }
    if ($sys.Count -eq 0) { foreach ($s in (Get-SystemList $Root)) { $sys += [pscustomobject]@{ name = $s.Name; lang = $s.Lang } } }
    if ($sys.Count -eq 0) { $sys = @([pscustomobject]@{ name = 'EC'; lang = 'cpp' }, [pscustomobject]@{ name = 'UI'; lang = 'csharp' }) }
    return [pscustomobject]@{ dir = $dir; systems = $sys }
}

function Save-Defaults {
    param($Values)
    $cfgFile = Join-Path $Root '.harness/config.json'
    $cfg = [ordered]@{}
    if (Test-Path -LiteralPath $cfgFile) {
        $cur = (Read-Utf8File $cfgFile) | ConvertFrom-Json
        foreach ($p in $cur.PSObject.Properties) { $cfg[$p.Name] = $p.Value }
    }
    $cfg['projectDefaults'] = [pscustomobject]@{
        dir = [string]$Values.dir
        systems = @($Values.systems | Where-Object { $_ -and $_.name } | ForEach-Object { [pscustomobject]@{ name = [string]$_.name; lang = [string]$_.lang } })
    }
    New-Item -ItemType Directory -Path (Join-Path $Root '.harness') -Force | Out-Null
    Write-Utf8File $cfgFile (([pscustomobject]$cfg) | ConvertTo-Json -Depth 6)
}

function Test-Values {
    param($Values)
    $errs = @()
    if ([string]$Values.id -notmatch '^P-[A-Za-z0-9][A-Za-z0-9-]*$') { $errs += '案件IDは P- で始まる英数字とハイフンにしてください（例：P-2026-07）。' }
    if (-not ([string]$Values.name).Trim()) { $errs += '案件名を入れてください。' }
    if (-not ([string]$Values.dir).Trim()) { $errs += '作る場所を入れてください。' }
    foreach ($s in @($Values.systems)) {
        if (-not $s) { continue }
        $n = ([string]$s.name).Trim(); $p = ([string]$s.path).Trim()
        if (-not $n -and -not $p) { continue }
        if ($n -notmatch '^[A-Za-z0-9_-]+$') { $errs += "既存システムの名前「$n」は英数字・ハイフン・下線で書いてください（例：EC、UI）。" }
        elseif (-not $p) { $errs += "$n のソースの場所を入れてください。" }
        elseif ($p.Contains(',') -or $p.Contains('|')) { $errs += "$n の場所に「,」や「|」は使えません。" }
    }
    return $errs
}

function Invoke-NewProject {
    param($Values)
    $specs = @()
    foreach ($s in @($Values.systems)) {
        if (-not $s -or -not ([string]$s.name).Trim() -or -not ([string]$s.path).Trim()) { continue }
        $l = [string]$s.lang
        $specs += ("{0}={1}{2}" -f ([string]$s.name).Trim(), ([string]$s.path).Trim(), $(if ($langs -contains $l) { "|$l" } else { '' }))
    }
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'new-project.ps1'),
        '-Id', ([string]$Values.id).Trim(), '-Name', ([string]$Values.name).Trim(), '-Dir', ([string]$Values.dir).Trim(), '-ReplaceSystems')
    if ($specs.Count -gt 0) { $a += @('-System', ($specs -join ',')) }
    $exe = (Get-Process -Id $PID).Path
    Push-Location $Root
    try { & $exe @a; $code = $LASTEXITCODE } finally { Pop-Location }
    if ($code -eq 0) { Save-Defaults $Values }
    if ($specs.Count -eq 0) { Write-Output '注意: 既存システムを指定していません。案件のリポジトリで /harness-systems を使って指定してください。' }
    return $code
}

# ---- 画面を出さない（チャットで答えた値、テスト）
if ($ValuesFile) {
    if (-not (Test-Path -LiteralPath $ValuesFile)) { Write-Output "エラー: $ValuesFile がありません。"; exit 1 }
    $v = (Read-Utf8File $ValuesFile) | ConvertFrom-Json
    $errs = @(Test-Values $v)
    if ($errs.Count -gt 0) { foreach ($e in $errs) { Write-Output "エラー: $e" }; exit 1 }
    $code = Invoke-NewProject $v
    exit $code
}

# ---- 画面（Windows のみ）
$onWindows = ($PSVersionTable.PSEdition -eq 'Desktop') -or $IsWindows
if (-not $onWindows) { Write-Output '画面を出せません（Windows ではありません）。チャットで答えてください。'; exit 2 }
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $exe = (Get-Process -Id $PID).Path
    & $exe -NoProfile -STA -ExecutionPolicy Bypass -File $PSCommandPath -Root $Root
    exit $LASTEXITCODE
}
try {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
} catch { Write-Output '画面を出せません（Windows フォームを読み込めません）。チャットで答えてください。'; exit 2 }
[System.Windows.Forms.Application]::EnableVisualStyles()

$def = Get-Defaults
$form = New-Object System.Windows.Forms.Form
$form.Text = '案件を作る'
$form.Font = New-Object System.Drawing.Font('Yu Gothic UI', 10)
$form.Size = New-Object System.Drawing.Size(860, 600)
$form.StartPosition = 'CenterScreen'
$form.TopMost = $true

function New-Label([string]$Text, [int]$X, [int]$Y) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text; $l.Location = New-Object System.Drawing.Point($X, $Y); $l.AutoSize = $true
    $form.Controls.Add($l)
}
function New-TextBox([int]$X, [int]$Y, [int]$W, [string]$Text) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Location = New-Object System.Drawing.Point($X, $Y); $t.Size = New-Object System.Drawing.Size($W, 28); $t.Text = $Text
    $form.Controls.Add($t)
    return $t
}
function Select-Folder([string]$Start) {
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = 'フォルダを選んでください'
    if ($Start -and (Test-Path -LiteralPath $Start)) { $d.SelectedPath = $Start }
    if ($d.ShowDialog($form) -eq 'OK') { return $d.SelectedPath }
    return $null
}

New-Label '案件ID（例：P-2026-07）' 16 12
$tbId = New-TextBox 16 38 200 ''
New-Label '案件名' 232 12
$tbName = New-TextBox 232 38 596 ''
New-Label '作る場所（この下に <案件ID> のフォルダができます）' 16 80
$tbDir = New-TextBox 16 106 700 ($def.dir -replace '/', '\')
$btDir = New-Object System.Windows.Forms.Button
$btDir.Text = '参照…'; $btDir.Location = New-Object System.Drawing.Point(724, 104); $btDir.Size = New-Object System.Drawing.Size(104, 30)
$btDir.Add_Click({ $p = Select-Folder $tbDir.Text; if ($p) { $tbDir.Text = $p } })
$form.Controls.Add($btDir)

New-Label 'この案件でベースにする既存システム（名前・ソースの場所・言語）。場所は「参照…」で選びます。' 16 150
$grid = New-Object System.Windows.Forms.DataGridView
$grid.Location = New-Object System.Drawing.Point(16, 178)
$grid.Size = New-Object System.Drawing.Size(812, 300)
$grid.AllowUserToAddRows = $true
$grid.RowHeadersWidth = 28
$cName = New-Object System.Windows.Forms.DataGridViewTextBoxColumn; $cName.HeaderText = '名前'; $cName.Width = 110
$cPath = New-Object System.Windows.Forms.DataGridViewTextBoxColumn; $cPath.HeaderText = 'ソースの場所'; $cPath.Width = 470
$cBrowse = New-Object System.Windows.Forms.DataGridViewButtonColumn; $cBrowse.HeaderText = ''; $cBrowse.Text = '参照…'; $cBrowse.UseColumnTextForButtonValue = $true; $cBrowse.Width = 70
$cLang = New-Object System.Windows.Forms.DataGridViewComboBoxColumn; $cLang.HeaderText = '言語'; $cLang.Width = 110
foreach ($l in @('') + $langs) { [void]$cLang.Items.Add($l) }
$grid.Columns.AddRange([System.Windows.Forms.DataGridViewColumn[]]@($cName, $cPath, $cBrowse, $cLang))
foreach ($s in $def.systems) { [void]$grid.Rows.Add($s.name, '', $null, $(if ($langs -contains $s.lang) { $s.lang } else { '' })) }
$grid.Add_CellContentClick({
    param($sender, $e)
    if ($e.ColumnIndex -eq 2 -and $e.RowIndex -ge 0) {
        $row = $grid.Rows[$e.RowIndex]
        $p = Select-Folder ([string]$row.Cells[1].Value)
        if ($p) { $row.Cells[1].Value = $p }
    }
})
$form.Controls.Add($grid)

$btOk = New-Object System.Windows.Forms.Button
$btOk.Text = '案件を作る'; $btOk.Location = New-Object System.Drawing.Point(604, 500); $btOk.Size = New-Object System.Drawing.Size(110, 36)
$btCancel = New-Object System.Windows.Forms.Button
$btCancel.Text = 'キャンセル'; $btCancel.Location = New-Object System.Drawing.Point(718, 500); $btCancel.Size = New-Object System.Drawing.Size(110, 36)
$btCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
$form.CancelButton = $btCancel
$script:result = $null
$btOk.Add_Click({
    $grid.EndEdit()
    $rows = @()
    foreach ($row in $grid.Rows) {
        if ($row.IsNewRow) { continue }
        $rows += [pscustomobject]@{ name = ([string]$row.Cells[0].Value).Trim(); path = ([string]$row.Cells[1].Value).Trim(); lang = [string]$row.Cells[3].Value }
    }
    $v = [pscustomobject]@{ id = $tbId.Text.Trim(); name = $tbName.Text.Trim(); dir = $tbDir.Text.Trim(); systems = $rows }
    $errs = @(Test-Values $v)
    if ($errs.Count -gt 0) { [void][System.Windows.Forms.MessageBox]::Show($form, ($errs -join "`n"), '確認'); return }
    if (@($rows | Where-Object { $_.name -and $_.path }).Count -eq 0) {
        $ans = [System.Windows.Forms.MessageBox]::Show($form, '既存システムを指定していません。このまま作りますか？（あとで /harness-systems で指定できます）', '確認', 'YesNo')
        if ($ans -ne 'Yes') { return }
    }
    $script:result = $v
    $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $form.Close()
})
$form.Controls.Add($btOk)
$form.Controls.Add($btCancel)
$form.Add_Shown({ $form.Activate(); $tbId.Focus() })

$dr = $form.ShowDialog()
if ($dr -ne [System.Windows.Forms.DialogResult]::OK -or -not $script:result) { Write-Output 'キャンセルしました（何も作っていません）。'; exit 3 }
$code = Invoke-NewProject $script:result
exit $code
