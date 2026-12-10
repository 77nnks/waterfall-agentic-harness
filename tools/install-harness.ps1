<#
.SYNOPSIS
  このハーネスを、対象のリポジトリ（開発用のローカルリポジトリ）に入れる。

.DESCRIPTION
  ハーネスのリポジトリで実行し、-Target に対象のリポジトリを指定する。
    - ハーネスのファイル（エージェント、Skill、フック、スクリプト、テンプレートなど）をコピーする
    - 対象のリポジトリに合わせて書き換えるファイル（copilot-instructions.md、
      lint/exclude.txt）は、なければコピーし、あれば残す
    - 空のフォルダ（knowledge/findings など）を作り、.gitignore に .harness/ を足す
  既にあるファイルは上書きしない。-Update を付けると、ハーネスのファイルだけを新しい版に置き換える
  （ナレッジ、copilot-instructions.md など、案件で書き換えたものは置き換えない）。

  サンプル（samples/）、テスト（tests/）、ハーネス自身の README.md はコピーしない。
  マニュアル類は対象の docs/harness/ に置く。

.EXAMPLE
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/install-harness.ps1 -Target C:\dev\product
.EXAMPLE
  # ハーネスを新しい版に更新する
  pwsh -NoProfile -ExecutionPolicy Bypass -File tools/install-harness.ps1 -Target C:\dev\product -Update
#>
param(
    [Parameter(Mandatory)][string]$Target,
    [switch]$Update
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib/Harness.psm1') -Force
$source = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$dest = [System.IO.Path]::GetFullPath($Target)

if (-not (Test-Path -LiteralPath (Join-Path $dest '.git'))) { Write-Output "エラー: $dest は Git リポジトリではありません。"; exit 1 }
if ($dest.TrimEnd('\', '/') -eq $source.TrimEnd('\', '/')) { Write-Output 'エラー: ハーネス自身には入れられません。'; exit 1 }

# ハーネスのファイル（-Update で置き換える）
$harnessItems = @(
    'AGENTS.md', '.gitattributes',
    '.github/agents', '.github/skills', '.github/hooks', '.github/instructions',
    '.githooks', 'tools', 'templates',
    'lint/rules', 'lint/tests', 'lint/README.md',
    'knowledge/README.md', 'knowledge/categories.md'
)
# 案件で書き換えるファイル（なければコピー、あれば残す）
$projectItems = @(
    '.github/copilot-instructions.md'
)
# マニュアル類（コピー先を変える）
$docItems = @{
    'docs/design-overview.md' = 'docs/harness/design-overview.md'
    'docs/verification.md'    = 'docs/harness/verification.md'
    'docs/operation-manual.md' = 'docs/harness/operation-manual.md'
    'docs/user-guide.html'     = 'docs/harness/user-guide.html'
    'docs/images'              = 'docs/harness/images'
}
$emptyDirs = @('knowledge/inbox', 'knowledge/projects', 'tasks', 'docs/design')

$copied = 0; $replaced = 0; $kept = @()
function Copy-One {
    param([string]$From, [string]$To, [bool]$Overwrite)
    if (Test-Path -LiteralPath $To) {
        if (-not $Overwrite) { $script:kept += $To.Substring($dest.Length).TrimStart('\', '/'); return }
        $script:replaced++
    } else { $script:copied++ }
    $dir = Split-Path -Parent $To
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Copy-Item -LiteralPath $From -Destination $To -Force
}
function Copy-Tree {
    param([string]$Rel, [bool]$Overwrite, [string]$DestRel = $null)
    $src = Join-Path $source $Rel
    if (-not (Test-Path -LiteralPath $src)) { return }
    $dstRoot = Join-Path $dest $(if ($DestRel) { $DestRel } else { $Rel })
    if (Test-Path -LiteralPath $src -PathType Leaf) { Copy-One $src $dstRoot $Overwrite; return }
    foreach ($f in (Get-ChildItem -LiteralPath $src -Recurse -File)) {
        $sub = $f.FullName.Substring($src.Length).TrimStart('\', '/')
        Copy-One $f.FullName (Join-Path $dstRoot $sub) $Overwrite
    }
}

foreach ($i in $harnessItems) { Copy-Tree $i ([bool]$Update) }
# 以前の版の依頼（プロンプトファイル）は、スキル（.github/skills/<工程>/SKILL.md）に移したので片付ける。
#   Copilot ハーネス（VS Code の既定）はプロンプトファイルを読まない
$oldPrompts = Join-Path $dest '.github/prompts'
if (Test-Path -LiteralPath $oldPrompts) {
    foreach ($n in @(@((Get-OldSkillNames).Keys) + @('next', 'start-wave'))) {
        $old = Join-Path $oldPrompts "$n.prompt.md"
        if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force; Write-Output "以前の版の依頼を片付けました：.github/prompts/$n.prompt.md" }
    }
    if (@(Get-ChildItem -LiteralPath $oldPrompts -Force).Count -eq 0) { Remove-Item -LiteralPath $oldPrompts -Force }
}
# 以前の版のスキル（名前に harness- がないもの）は、名前を変えたので片付ける（同じ依頼が2つ出ないように）
$oldMap = Get-OldSkillNames
foreach ($o in @($oldMap.Keys)) {
    $od = Join-Path $dest ".github/skills/$o"
    if ((Test-Path -LiteralPath (Join-Path $od 'SKILL.md')) -and (Test-Path -LiteralPath (Join-Path $source ".github/skills/$($oldMap[$o])/SKILL.md"))) {
        Remove-Item -LiteralPath $od -Recurse -Force
        Write-Output "以前の版の依頼を片付けました：/$o（今は /$($oldMap[$o])）"
    }
}
foreach ($i in $projectItems) { Copy-Tree $i $false }
foreach ($k in $docItems.Keys) { Copy-Tree $k ([bool]$Update) $docItems[$k] }
$excl = Join-Path $dest 'lint/exclude.txt'
if (-not (Test-Path -LiteralPath $excl)) {
    Write-Utf8File $excl "# 独自Lintルールの対象外にするパス（リポジトリルートからの前方一致、1行に1つ）`n# lint/tests/ は常に対象外`n"
    $copied++
}
foreach ($d in $emptyDirs) {
    $full = Join-Path $dest $d
    if (-not (Test-Path -LiteralPath $full)) { New-Item -ItemType Directory -Path $full -Force | Out-Null }
    if (@(Get-ChildItem -LiteralPath $full -Force).Count -eq 0) { Write-Utf8File (Join-Path $full '.gitkeep') '' }
}
$gi = Join-Path $dest '.gitignore'
$giText = $(if (Test-Path -LiteralPath $gi) { Read-Utf8File $gi } else { '' })
if ($giText -notmatch '(?m)^\.harness/\s*$') { Write-Utf8File $gi ($giText.TrimEnd() + "`n`n# ハーネスのPCごとの設定`n.harness/`n") }

Write-Output ("コピー {0} 件、置き換え {1} 件、既にあるため残した {2} 件" -f $copied, $replaced, $kept.Count)
foreach ($k in ($kept | Select-Object -First 15)) { Write-Output "  残した: $k" }
if ($kept.Count -gt 15) { Write-Output "  …ほか $($kept.Count - 15) 件" }
Write-Output ''
Write-Output '次の手順（対象のリポジトリを VS Code で開き、Copilot Chat で頼む）：'
Write-Output '  1. /harness-setup で、このPCの設定（汎用ナレッジ）と診断をする'
Write-Output '  2. .github/copilot-instructions.md を対象システムに合わせて書く'
Write-Output '  3. 追加されたファイルを commit する（件名は [HARNESS] …）'
exit 0
