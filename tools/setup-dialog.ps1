<#
.SYNOPSIS
  初期セットアップの入力画面（Windows）。汎用ナレッジ、担当者の名前、NGワードを1つの画面で入力し、
  このリポジトリの .harness/ に保存する。既存システムの場所は案件ごとに違うので、ここでは扱わない（/new-project の入力画面で指定する）。
.DESCRIPTION
  人は Copilot Chat の /setup で使う（operator が実行する）。画面を閉じるまで待ち、保存した内容を表示する。
  チャットでの質問と答えのやり取りを減らすため、入力はこの画面でまとめて行う。

  画面に出るもの（今の設定が最初から入っている）
    - 汎用ナレッジの置き場所（任意。案件のリポジトリの外。なければ作る）
    - 担当者の名前（.c・.cpp の修正コメントに入る）
    - NGワード（commit に含めてはいけない語。1行に1つ）

  -ValuesFile を付けると画面を出さず、JSON の値で保存する（チャットで答えた値の保存と、テストに使う）
    { "sharedKnowledge": "C:/dev/waterfall-knowledge", "author": "<担当者名>", "ngWords": [ "<客先名>" ] }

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

function Get-CurrentValues {
    $cfg = Get-HarnessConfig $Root
    $ng = @()
    $ngFile = Join-Path $Root '.harness/ng-words.txt'
    if (Test-Path -LiteralPath $ngFile) {
        foreach ($l in (Get-TextLines (Read-Utf8File $ngFile))) { $t = $l.Trim(); if ($t -and -not $t.StartsWith('#')) { $ng += $t } }
    }
    return [pscustomobject]@{
        sharedKnowledge = [string]$cfg.sharedKnowledge
        author = [string]$cfg.author
        ngWords = $ng
    }
}

function Save-Values {
    param($Values)
    $notes = @()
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
$form.Size = New-Object System.Drawing.Size(860, 440)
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

New-Label '汎用ナレッジの置き場所（任意。案件のリポジトリの外。なければ作ります）' 16
$tbSk = New-Object System.Windows.Forms.TextBox
$tbSk.Location = New-Object System.Drawing.Point(16, 42); $tbSk.Size = New-Object System.Drawing.Size(700, 28); $tbSk.Text = ($cur.sharedKnowledge -replace '/', '\')
$form.Controls.Add($tbSk)
$btSk = New-Object System.Windows.Forms.Button
$btSk.Text = '参照…'; $btSk.Location = New-Object System.Drawing.Point(724, 40); $btSk.Size = New-Object System.Drawing.Size(104, 30)
$btSk.Add_Click({ $p = Select-Folder $tbSk.Text; if ($p) { $tbSk.Text = $p } })
$form.Controls.Add($btSk)

New-Label '担当者の名前（.c・.cpp の修正コメントに入ります）' 84
$tbAu = New-Object System.Windows.Forms.TextBox
$tbAu.Location = New-Object System.Drawing.Point(16, 110); $tbAu.Size = New-Object System.Drawing.Size(300, 28); $tbAu.Text = $cur.author
$form.Controls.Add($tbAu)

New-Label 'NGワード（客先名など、commit に含めてはいけない語。1行に1つ）' 152
$tbNg = New-Object System.Windows.Forms.TextBox
$tbNg.Location = New-Object System.Drawing.Point(16, 178); $tbNg.Size = New-Object System.Drawing.Size(812, 140)
$tbNg.Multiline = $true; $tbNg.ScrollBars = 'Vertical'; $tbNg.AcceptsReturn = $true
$tbNg.Text = ($cur.ngWords -join "`r`n")
$form.Controls.Add($tbNg)

$btOk = New-Object System.Windows.Forms.Button
$btOk.Text = '保存する'; $btOk.Location = New-Object System.Drawing.Point(604, 340); $btOk.Size = New-Object System.Drawing.Size(110, 36)
$btCancel = New-Object System.Windows.Forms.Button
$btCancel.Text = 'キャンセル'; $btCancel.Location = New-Object System.Drawing.Point(718, 340); $btCancel.Size = New-Object System.Drawing.Size(110, 36)
$btCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
$form.CancelButton = $btCancel
$script:result = $null
$btOk.Add_Click({
    $script:result = [pscustomobject]@{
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
