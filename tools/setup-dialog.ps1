<#
.SYNOPSIS
  初期セットアップの入力画面（Windows）。既存システム、汎用ナレッジ、担当者の名前、NGワードを1つの画面で入力し、
  このリポジトリの .harness/ に保存する。
.DESCRIPTION
  人は Copilot Chat の /setup で使う（operator が実行する）。画面を閉じるまで待ち、保存した内容を表示する。
  チャットでの質問と答えのやり取りを減らすため、入力はこの画面でまとめて行う。

  画面に出るもの（今の設定が最初から入っている）
    - 既存システム：名前（EC、UI など）、ソースの場所（「参照…」でフォルダを選ぶ）、言語（cpp / c / csharp / other）
    - 汎用ナレッジの置き場所（任意。案件のリポジトリの外。なければ作る）
    - 担当者の名前（.c・.cpp の修正コメントに入る）
    - NGワード（commit に含めてはいけない語。1行に1つ）

  -ValuesFile を付けると画面を出さず、JSON の値で保存する（チャットで答えた値の保存と、テストに使う）
    { "systems": [ { "name": "EC", "path": "C:/src/EC", "lang": "cpp" } ],
      "sharedKnowledge": "C:/dev/waterfall-knowledge", "author": "<担当者名>", "ngWords": [ "<客先名>" ] }

  終了コード：0 保存した ／ 3 キャンセルした ／ 2 画面を出せない（Windows 以外など。チャットで答えてもらう）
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

function Get-CurrentValues {
    $cfg = Get-HarnessConfig $Root
    $ng = @()
    $ngFile = Join-Path $Root '.harness/ng-words.txt'
    if (Test-Path -LiteralPath $ngFile) {
        foreach ($l in (Get-TextLines (Read-Utf8File $ngFile))) { $t = $l.Trim(); if ($t -and -not $t.StartsWith('#')) { $ng += $t } }
    }
    $sys = @()
    foreach ($s in (Get-SystemList $Root)) { $sys += [pscustomobject]@{ name = $s.Name; path = ($s.Path -replace '/', '\'); lang = $s.Lang } }
    return [pscustomobject]@{
        systems = $sys
        sharedKnowledge = [string]$cfg.sharedKnowledge
        author = [string]$cfg.author
        ngWords = $ng
    }
}

function Save-Values {
    param($Values)
    $notes = @()
    # 既存システム：入力された一覧で置き換える（消した行は設定からも消す）
    $cfgFile = Join-Path $Root '.harness/config.json'
    $cfg = [ordered]@{}
    if (Test-Path -LiteralPath $cfgFile) {
        $cur = (Read-Utf8File $cfgFile) | ConvertFrom-Json
        foreach ($p in $cur.PSObject.Properties) { $cfg[$p.Name] = $p.Value }
    }
    $cfg['systems'] = [pscustomobject]@{}
    New-Item -ItemType Directory -Path (Join-Path $Root '.harness') -Force | Out-Null
    Write-Utf8File $cfgFile (([pscustomobject]$cfg) | ConvertTo-Json -Depth 5)
    foreach ($s in @($Values.systems)) {
        if (-not $s -or -not $s.name -or -not $s.path) { continue }
        $lang = [string]$s.lang
        if ($lang -and $langs -notcontains $lang) { $notes += "注意: $($s.name) の言語「$lang」は使えないので、空にしました（cpp / c / csharp / other）"; $lang = '' }
        $r = Set-SystemConfig -Root $Root -Name ([string]$s.name) -Path ([string]$s.path) -Lang $lang
        Write-Output ("既存システム：{0} = {1}{2}{3}" -f $r.Name, $r.Path, $(if ($r.Lang) { "（$($r.Lang)）" } else { '' }), $(if ($r.Exists) { '' } else { '　注意: フォルダがまだありません' }))
    }
    if (@($Values.systems | Where-Object { $_ -and $_.name -and $_.path }).Count -eq 0) { $notes += '注意: 既存システムがありません。影響調査とコピーができません' }
    # 汎用ナレッジ
    $sk = ([string]$Values.sharedKnowledge).Trim()
    if ($sk) {
        $o = & (Join-Path $PSScriptRoot 'init-shared-knowledge.ps1') -Path $sk -Root $Root 2>&1
        foreach ($l in @($o)) { Write-Output "汎用ナレッジ：$l" }
    }
    # 担当者の名前
    $au = ([string]$Values.author).Trim()
    if ($au) { $null = & (Join-Path $PSScriptRoot 'set-author.ps1') -Name $au -Root $Root 2>&1; Write-Output "担当者の名前：$au" }
    else { $notes += '注意: 担当者の名前がありません（修正コメントに入りません）' }
    # NGワード：入力された一覧で置き換える
    $words = @($Values.ngWords | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
    $ngBody = @('# commit に含めてはいけない語（客先名など）。1行に1つ') + $words
    Write-Utf8File (Join-Path $Root '.harness/ng-words.txt') (($ngBody -join "`n") + "`n")
    Write-Output ("NGワード：{0} 語" -f $words.Count)
    # Git のフック（まだなら有効にする）
    $hp = (& git -C $Root config --get core.hooksPath 2>$null)
    if ($hp -ne '.githooks') {
        Push-Location $Root
        try { $null = & (Join-Path $PSScriptRoot 'install-hooks.ps1') 2>&1 } finally { Pop-Location }
        Write-Output 'Git のフックを有効にしました'
    }
    foreach ($n in $notes) { Write-Output $n }
    Write-Output '保存しました。'
}

# ---- 画面を出さない（チャットで答えた値、テスト）
if ($ValuesFile) {
    if (-not (Test-Path -LiteralPath $ValuesFile)) { Write-Output "エラー: $ValuesFile がありません。"; exit 1 }
    $v = (Read-Utf8File $ValuesFile) | ConvertFrom-Json
    Save-Values $v
    exit 0
}

# ---- 画面（Windows のみ）
$onWindows = ($PSVersionTable.PSEdition -eq 'Desktop') -or $IsWindows
if (-not $onWindows) { Write-Output '画面を出せません（Windows ではありません）。チャットで答えてください。'; exit 2 }
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    # フォルダを選ぶ画面は STA が要る。STA で起動し直す
    $exe = (Get-Process -Id $PID).Path
    $a = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Root', $Root)
    & $exe @a
    exit $LASTEXITCODE
}
try {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
} catch { Write-Output '画面を出せません（Windows フォームを読み込めません）。チャットで答えてください。'; exit 2 }
[System.Windows.Forms.Application]::EnableVisualStyles()

$cur = Get-CurrentValues
$font = New-Object System.Drawing.Font('Yu Gothic UI', 10)
$form = New-Object System.Windows.Forms.Form
$form.Text = 'ハーネスの初期セットアップ'
$form.Font = $font
$form.Size = New-Object System.Drawing.Size(860, 680)
$form.StartPosition = 'CenterScreen'
$form.TopMost = $true

function New-Label([string]$Text, [int]$Y) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text; $l.Location = New-Object System.Drawing.Point(16, $Y); $l.AutoSize = $true
    $form.Controls.Add($l)
}
function Select-Folder([string]$Start) {
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = 'フォルダを選んでください'
    if ($Start -and (Test-Path -LiteralPath $Start)) { $d.SelectedPath = $Start }
    if ($d.ShowDialog($form) -eq 'OK') { return $d.SelectedPath }
    return $null
}

New-Label '既存システム（名前・ソースの場所・言語）。EC と UI のように、場所も言語も違うものを並べられます。案件ごとの場所は /new-project で変えられます。' 12
$grid = New-Object System.Windows.Forms.DataGridView
$grid.Location = New-Object System.Drawing.Point(16, 40)
$grid.Size = New-Object System.Drawing.Size(812, 200)
$grid.AllowUserToAddRows = $true
$grid.RowHeadersWidth = 28
$cName = New-Object System.Windows.Forms.DataGridViewTextBoxColumn; $cName.HeaderText = '名前'; $cName.Width = 110
$cPath = New-Object System.Windows.Forms.DataGridViewTextBoxColumn; $cPath.HeaderText = 'ソースの場所'; $cPath.Width = 470
$cBrowse = New-Object System.Windows.Forms.DataGridViewButtonColumn; $cBrowse.HeaderText = ''; $cBrowse.Text = '参照…'; $cBrowse.UseColumnTextForButtonValue = $true; $cBrowse.Width = 70
$cLang = New-Object System.Windows.Forms.DataGridViewComboBoxColumn; $cLang.HeaderText = '言語'; $cLang.Width = 110
foreach ($l in @('') + $langs) { [void]$cLang.Items.Add($l) }
$grid.Columns.AddRange([System.Windows.Forms.DataGridViewColumn[]]@($cName, $cPath, $cBrowse, $cLang))
foreach ($s in $cur.systems) { [void]$grid.Rows.Add($s.name, $s.path, $null, $(if ($langs -contains $s.lang) { $s.lang } else { '' })) }
$grid.Add_CellContentClick({
    param($sender, $e)
    if ($e.ColumnIndex -eq 2 -and $e.RowIndex -ge 0) {
        $row = $grid.Rows[$e.RowIndex]
        $p = Select-Folder ([string]$row.Cells[1].Value)
        if ($p) { $row.Cells[1].Value = $p }
    }
})
$form.Controls.Add($grid)

New-Label '汎用ナレッジの置き場所（任意。案件のリポジトリの外。なければ作ります）' 254
$tbSk = New-Object System.Windows.Forms.TextBox
$tbSk.Location = New-Object System.Drawing.Point(16, 280); $tbSk.Size = New-Object System.Drawing.Size(700, 28); $tbSk.Text = ($cur.sharedKnowledge -replace '/', '\')
$form.Controls.Add($tbSk)
$btSk = New-Object System.Windows.Forms.Button
$btSk.Text = '参照…'; $btSk.Location = New-Object System.Drawing.Point(724, 278); $btSk.Size = New-Object System.Drawing.Size(104, 30)
$btSk.Add_Click({ $p = Select-Folder $tbSk.Text; if ($p) { $tbSk.Text = $p } })
$form.Controls.Add($btSk)

New-Label '担当者の名前（.c・.cpp の修正コメントに入ります）' 322
$tbAu = New-Object System.Windows.Forms.TextBox
$tbAu.Location = New-Object System.Drawing.Point(16, 348); $tbAu.Size = New-Object System.Drawing.Size(300, 28); $tbAu.Text = $cur.author
$form.Controls.Add($tbAu)

New-Label 'NGワード（客先名など、commit に含めてはいけない語。1行に1つ）' 390
$tbNg = New-Object System.Windows.Forms.TextBox
$tbNg.Location = New-Object System.Drawing.Point(16, 416); $tbNg.Size = New-Object System.Drawing.Size(812, 140)
$tbNg.Multiline = $true; $tbNg.ScrollBars = 'Vertical'; $tbNg.AcceptsReturn = $true
$tbNg.Text = ($cur.ngWords -join "`r`n")
$form.Controls.Add($tbNg)

$btOk = New-Object System.Windows.Forms.Button
$btOk.Text = '保存する'; $btOk.Location = New-Object System.Drawing.Point(604, 580); $btOk.Size = New-Object System.Drawing.Size(110, 36)
$btCancel = New-Object System.Windows.Forms.Button
$btCancel.Text = 'キャンセル'; $btCancel.Location = New-Object System.Drawing.Point(718, 580); $btCancel.Size = New-Object System.Drawing.Size(110, 36)
$btCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
$form.CancelButton = $btCancel
$script:result = $null
$btOk.Add_Click({
    $grid.EndEdit()
    $rows = @()
    foreach ($row in $grid.Rows) {
        if ($row.IsNewRow) { continue }
        $n = ([string]$row.Cells[0].Value).Trim(); $p = ([string]$row.Cells[1].Value).Trim(); $l = [string]$row.Cells[3].Value
        if (-not $n -and -not $p) { continue }
        if ($n -notmatch '^[A-Za-z0-9_-]+$') { [void][System.Windows.Forms.MessageBox]::Show($form, "名前「$n」は英数字・ハイフン・下線で書いてください（例：EC、UI）。", '確認'); return }
        if (-not $p) { [void][System.Windows.Forms.MessageBox]::Show($form, "$n のソースの場所を入れてください。", '確認'); return }
        $rows += [pscustomobject]@{ name = $n; path = $p; lang = $l }
    }
    $script:result = [pscustomobject]@{
        systems = $rows
        sharedKnowledge = $tbSk.Text
        author = $tbAu.Text
        ngWords = @($tbNg.Text -split "`r?`n")
    }
    $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $form.Close()
})
$form.Controls.Add($btOk)
$form.Controls.Add($btCancel)
$form.Add_Shown({ $form.Activate() })

$dr = $form.ShowDialog()
if ($dr -ne [System.Windows.Forms.DialogResult]::OK -or -not $script:result) { Write-Output 'キャンセルしました（何も変えていません）。'; exit 3 }
Save-Values $script:result
exit 0
