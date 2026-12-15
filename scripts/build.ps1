<#
.SYNOPSIS
  把 core/、skills/、workflows/、agents/、enforcement/ 轉成三個工具的 dist/。
.DESCRIPTION
  每次執行都會清空並重建 dist/。dist/ 不要手改，改來源再重跑。
  產生的內容與執行的作業系統無關：Windows 和 macOS build 出來的 dist/ 一模一樣。
  相容 Windows PowerShell 5.1 與 PowerShell 7（Windows、macOS）。
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts/build.ps1
  （Windows）
.EXAMPLE
  pwsh scripts/build.ps1
  （macOS）
#>
[CmdletBinding()]
param(
    # 輸出資料夾，預設 dist/；verify.ps1 會 build 到暫存資料夾來比對
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib/common.ps1')

$Root = Get-RepoRoot
$Dist = Join-Path $Root 'dist'
if ($OutDir) { $Dist = $OutDir }
$HeaderText = '由 scripts/build.ps1 產生，請改 ai-dev-rules 的來源（core/、skills/、workflows/、agents/、enforcement/），不要改這裡'
$MdHeader = "<!-- $HeaderText -->"
$HashHeader = "# $HeaderText"

# ---------- 讀取來源 ----------

function Get-Sources {
    $core = foreach ($f in Get-ChildItem (Join-Path $Root 'core') -Filter '*.md' -File | Sort-Object Name) {
        $fm = ConvertFrom-Frontmatter (Read-TextFile $f.FullName)
        [pscustomobject]@{ Id = $fm.Meta.id; Title = $fm.Meta.title; Body = $fm.Body }
    }
    $domains = foreach ($f in Get-ChildItem (Join-Path $Root 'core/domains') -Filter '*.md' -File | Sort-Object Name) {
        $fm = ConvertFrom-Frontmatter (Read-TextFile $f.FullName)
        $globs = @()
        if ($fm.Meta.Contains('globs')) { $globs = @($fm.Meta.globs) }
        [pscustomobject]@{ Id = $fm.Meta.id; Title = $fm.Meta.title; Description = $fm.Meta.description; Globs = $globs; Body = $fm.Body }
    }
    $skills = foreach ($d in Get-ChildItem (Join-Path $Root 'skills') -Directory | Sort-Object Name) {
        $fm = ConvertFrom-Frontmatter (Read-TextFile (Join-Path $d.FullName 'SKILL.md'))
        [pscustomobject]@{ Name = $fm.Meta.name; Description = $fm.Meta.description; Body = $fm.Body; SourceDir = $d.FullName }
    }
    $workflows = foreach ($f in Get-ChildItem (Join-Path $Root 'workflows') -Filter '*.md' -File | Sort-Object Name) {
        $fm = ConvertFrom-Frontmatter (Read-TextFile $f.FullName)
        $hint = ''
        if ($fm.Meta.Contains('argument-hint')) { $hint = $fm.Meta['argument-hint'] }
        [pscustomobject]@{ Name = $fm.Meta.name; Description = $fm.Meta.description; ArgumentHint = $hint; Body = $fm.Body }
    }
    $agents = foreach ($f in Get-ChildItem (Join-Path $Root 'agents') -Filter '*.md' -File | Sort-Object Name) {
        $fm = ConvertFrom-Frontmatter (Read-TextFile $f.FullName)
        [pscustomobject]@{ Name = $fm.Meta.name; Description = $fm.Meta.description; Body = $fm.Body }
    }
    return [pscustomobject]@{ Core = @($core); Domains = @($domains); Skills = @($skills); Workflows = @($workflows); Agents = @($agents) }
}

# ---------- 共用轉換 ----------

function Step-Headings([string]$Body) {
    # 合併多份文件時，標題全部降一級
    return ($Body -split "`n" | ForEach-Object {
            if ($_ -match '^#{1,5} ') { '#' + $_ } else { $_ }
        }) -join "`n"
}

function Join-CoreBodies($Items) {
    return ($Items | ForEach-Object { (Step-Headings $_.Body).TrimEnd() }) -join "`n`n"
}

function New-GlobalEntry($Items, [string]$ToolName) {
    $projectFiles = @{ claude = 'CLAUDE.md 或 AGENTS.md'; codex = 'AGENTS.md'; antigravity = 'AGENTS.md 或 GEMINI.md' }[$ToolName]
    $lines = @(
        $MdHeader
        ''
        '# 個人開發規範'
        ''
        "這些規則適用於所有專案。專案自己的 $projectFiles 有不同規定時，以專案為準。"
        '領域規範（網頁前端、後端 API、遊戲、媒體、教材、原型、腳本）放在 `domain-*` skills，需要時才載入。'
        ''
    )
    return ($lines -join "`n") + (Join-CoreBodies $Items) + "`n"
}

function Add-ExtraHeader([string]$Ext, [string]$Text) {
    # 依檔案類型加上「由 build.ps1 產生」註解；有 shebang 或 doctype 時放在第二行，不影響執行
    $c = switch ($Ext) {
        '.md' { return $MdHeader + "`n`n" + $Text }
        { $_ -in '.js', '.mjs', '.cjs', '.ts' } { "// $HeaderText"; break }
        { $_ -in '.sh', '.py', '.ps1', '.yaml', '.yml', '.toml' } { $HashHeader; break }
        { $_ -in '.html', '.htm', '.svg' } { $MdHeader; break }
        '.css' { "/* $HeaderText */"; break }
        default { $null }
    }
    if (-not $c) { return $Text }
    if ($Text -match '^(#!|<!doctype|<!DOCTYPE)[^\n]*\n') {
        $first = $Matches[0]
        return $first + $c + "`n" + $Text.Substring($first.Length)
    }
    return $c + "`n" + $Text
}

function Copy-SkillExtras([string]$SourceDir, [string]$TargetDir) {
    foreach ($item in Get-ChildItem $SourceDir -Recurse -File) {
        if ($item.Name -eq 'SKILL.md' -and $item.DirectoryName -eq $SourceDir) { continue }
        $rel = Get-RelativePath $SourceDir $item.FullName
        $dest = Join-Path $TargetDir $rel
        $text = Read-TextFile $item.FullName
        $text = Add-ExtraHeader $item.Extension $text
        Write-TextFile $dest $text
    }
}

function Write-Skill {
    param(
        [string]$TargetRoot,
        [ValidateSet('claude', 'codex', 'antigravity')][string]$Tool,
        [string]$Name,
        [string]$Description,
        [string]$Body,
        [switch]$Manual,
        [string]$ArgumentHint = '',
        [string]$SourceDir = ''
    )
    $dir = Join-Path $TargetRoot $Name
    $fm = @('---', "name: $Name", ('description: ' + (ConvertTo-YamlScalar $Description)))
    if ($Tool -eq 'claude' -and $Manual) {
        $fm += 'disable-model-invocation: true'
        if ($ArgumentHint) { $fm += ('argument-hint: ' + (ConvertTo-YamlScalar $ArgumentHint)) }
    }
    $fm += '---'
    $text = $Body
    if ($Tool -ne 'claude') {
        # Codex 與 Antigravity 不會替換 $ARGUMENTS，改寫成說明文字，保留 argument-hint 的預設行為
        $placeholder = '（呼叫時附帶的內容）'
        if ($ArgumentHint) { $placeholder = "（呼叫時附帶的內容，格式：$ArgumentHint）" }
        $text = $text.Replace('$ARGUMENTS', $placeholder)
    }
    $content = ($fm -join "`n") + "`n`n" + $MdHeader + "`n`n" + $text.TrimEnd() + "`n"
    Write-TextFile (Join-Path $dir 'SKILL.md') $content
    if ($SourceDir) { Copy-SkillExtras $SourceDir $dir }
    if ($Tool -eq 'codex' -and $Manual) {
        $yaml = @($HashHeader, 'policy:', '  allow_implicit_invocation: false') -join "`n"
        Write-TextFile (Join-Path $dir 'agents/openai.yaml') ($yaml + "`n")
    }
}

function Write-AllSkills([string]$TargetRoot, [string]$Tool, $Src) {
    foreach ($s in $Src.Skills) {
        Write-Skill -TargetRoot $TargetRoot -Tool $Tool -Name $s.Name -Description $s.Description -Body $s.Body -SourceDir $s.SourceDir
    }
    foreach ($d in $Src.Domains) {
        $body = "# $($d.Title)`n`n" + ($d.Body -replace '^# .*\n+', '')
        Write-Skill -TargetRoot $TargetRoot -Tool $Tool -Name ("domain-" + $d.Id) -Description $d.Description -Body $body
    }
    foreach ($w in $Src.Workflows) {
        Write-Skill -TargetRoot $TargetRoot -Tool $Tool -Name $w.Name -Description $w.Description -Body $w.Body -Manual -ArgumentHint $w.ArgumentHint
    }
}

function Write-Json([string]$Path, $Object) {
    Write-TextFile $Path ((ConvertTo-PrettyJson $Object) + "`n")
}

function Copy-Enforcement([string]$Name, [string]$Dest) {
    # .ps1 開頭加上產生註解；JSON 不能有註解，改由 dist/README.md 說明
    $text = Read-TextFile (Join-Path $Root "enforcement/$Name")
    if ($Name -match '\.ps1$') { $text = $HashHeader + "`n" + $text }
    Write-TextFile $Dest $text
}

# ---------- hook 指令（Windows、macOS 共用）----------
# hook 腳本在 Windows 用內建的 powershell.exe（5.1），在 macOS 用 pwsh（PowerShell 7）。
# -ExecutionPolicy 在非 Windows 會被忽略，所以參數兩邊一樣，只有執行檔不同。
# - Claude Code 專案層：交給 sh/bash，執行時才挑執行檔，同一份設定兩個系統都能用
# - Claude Code 全域：沒有依系統切換的方式，寫 {{PS}}，由 install.ps1 換成這台電腦的 PowerShell

function New-PwshHookCommand([string]$Exe, [string]$ScriptPath, [string]$Tool) {
    return "$Exe -NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`" -Tool $Tool"
}

function New-PwshHookArgs([string]$ScriptPath, [string]$Tool) {
    return @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath, '-Tool', $Tool)
}

function New-ShLauncher([string]$ScriptPath, [string]$Tool) {
    # POSIX sh 片段：先找 powershell.exe（Windows 的 Git Bash），再找 pwsh（macOS）。
    # 桌面 App 的 PATH 常常沒有 Homebrew 路徑，所以也直接檢查 pwsh 的常見安裝位置。
    $find = 'for p in powershell.exe pwsh /usr/local/bin/pwsh /opt/homebrew/bin/pwsh; do command -v "$p" >/dev/null 2>&1 && break; done; '
    return $find + (New-PwshHookCommand '"$p"' $ScriptPath $Tool)
}

function New-ClaudeProjectHook([string]$Script, [int]$Timeout) {
    return [ordered]@{
        type    = 'command'
        shell   = 'bash'
        command = (New-ShLauncher ('$CLAUDE_PROJECT_DIR/.claude/hooks/' + $Script) 'claude')
        timeout = $Timeout
    }
}

# ---------- 開始 ----------

$src = Get-Sources
if (Test-Path -LiteralPath $Dist) { Remove-Item -LiteralPath $Dist -Recurse -Force }

$alwaysIds = @('00-communication', '01-workflow')
$claudeEntry = @($src.Core | Where-Object { $alwaysIds -contains $_.Id })
$claudeRules = @($src.Core | Where-Object { $alwaysIds -notcontains $_.Id })
$perm = Read-TextFile (Join-Path $Root 'enforcement/claude-permissions.json') | ConvertFrom-Json
$PreMatcherClaude = 'Bash|PowerShell|Read|Edit|Write|MultiEdit|NotebookEdit|Grep|Glob'
# Codex 與 Antigravity 只拿大方向：溝通、工作流程、Git、安全；細節由各工具自己的設定決定
$otherToolIds = @('00-communication', '01-workflow', '03-git', '05-security-safety')
$otherToolCore = @($src.Core | Where-Object { $otherToolIds -contains $_.Id })

# ===== Claude Code：global（對應 ~/.claude/）=====
$cg = Join-Path $Dist 'claude-code/global'
Write-TextFile (Join-Path $cg 'CLAUDE.md') (New-GlobalEntry $claudeEntry 'claude')
foreach ($c in $claudeRules) {
    Write-TextFile (Join-Path $cg "rules/$($c.Id).md") ($MdHeader + "`n`n" + $c.Body.TrimEnd() + "`n")
}
Write-AllSkills (Join-Path $cg 'skills') 'claude' $src
foreach ($a in $src.Agents) {
    $text = @('---', "name: $($a.Name)", ('description: ' + (ConvertTo-YamlScalar $a.Description)), 'tools: Read, Grep, Glob, Bash', '---', '', $MdHeader, '', $a.Body.TrimEnd()) -join "`n"
    Write-TextFile (Join-Path $cg "agents/$($a.Name).md") ($text + "`n")
}
Copy-Enforcement 'block-dangerous.ps1' (Join-Path $cg 'hooks/block-dangerous.ps1')
Write-Json (Join-Path $cg 'settings.json') ([ordered]@{
        '$schema'   = 'https://json.schemastore.org/claude-code-settings.json'
        permissions = [ordered]@{ deny = @($perm.deny); ask = @($perm.ask) }
        hooks       = [ordered]@{
            PreToolUse = @([ordered]@{
                    matcher = $PreMatcherClaude
                    hooks   = @([ordered]@{
                            type    = 'command'
                            command = '{{PS}}'
                            args    = (New-PwshHookArgs '{{HOME}}/.claude/hooks/block-dangerous.ps1' 'claude')
                            timeout = 30
                        })
                })
        }
    })

# ===== Claude Code：project（對應專案根目錄）=====
$cp = Join-Path $Dist 'claude-code/project'
Write-TextFile (Join-Path $cp 'CLAUDE.md') ("$MdHeader`n`n@AGENTS.md`n")
foreach ($d in $src.Domains) {
    $fm = ''
    if ($d.Globs.Count -gt 0) {
        $fm = "---`npaths:`n" + (($d.Globs | ForEach-Object { "  - `"$_`"" }) -join "`n") + "`n---`n`n"
    }
    Write-TextFile (Join-Path $cp ".claude/rules/$($d.Id).md") ($fm + $MdHeader + "`n`n" + $d.Body.TrimEnd() + "`n")
}
Copy-Enforcement 'block-dangerous.ps1' (Join-Path $cp '.claude/hooks/block-dangerous.ps1')
Copy-Enforcement 'format-on-edit.ps1' (Join-Path $cp '.claude/hooks/format-on-edit.ps1')
Write-Json (Join-Path $cp '.claude/settings.json') ([ordered]@{
        '$schema'   = 'https://json.schemastore.org/claude-code-settings.json'
        permissions = [ordered]@{ deny = @($perm.deny); ask = @($perm.ask) }
        hooks       = [ordered]@{
            PreToolUse  = @([ordered]@{
                    matcher = $PreMatcherClaude
                    hooks   = @(New-ClaudeProjectHook 'block-dangerous.ps1' 30)
                })
            PostToolUse = @([ordered]@{
                    matcher = 'Edit|Write|MultiEdit'
                    hooks   = @(New-ClaudeProjectHook 'format-on-edit.ps1' 60)
                })
        }
    })

# ===== Codex：global（對應 ~/.codex/）=====
# Codex 與 Antigravity 只放大方向（規範本文與 skills）；權限、沙箱、hook 交給各工具自己的設定
$xg = Join-Path $Dist 'codex/global'
Write-TextFile (Join-Path $xg 'AGENTS.md') (New-GlobalEntry $otherToolCore 'codex')
Write-AllSkills (Join-Path $xg 'skills') 'codex' $src

# ===== Antigravity：global（對應 ~/.gemini/）=====
$ag = Join-Path $Dist 'antigravity/global'
Write-TextFile (Join-Path $ag 'GEMINI.md') (New-GlobalEntry $otherToolCore 'antigravity')
Write-AllSkills (Join-Path $ag 'config/skills') 'antigravity' $src

# ===== dist 說明 =====
$readme = @"
$MdHeader

# dist/

這個資料夾由 ``scripts/build.ps1`` 產生，每次 build 會整個重建。要改內容請改 ``core/``、``skills/``、``workflows/``、``agents/``、``enforcement/``。

| 資料夾 | 安裝到 | 由誰安裝 |
|---|---|---|
| ``claude-code/global/`` | ``~/.claude/`` | ``install.ps1 -Tool claude`` |
| ``claude-code/project/`` | 專案根目錄 | ``new-project.ps1`` 或 ``install.ps1 -Scope project`` |
| ``codex/global/`` | ``~/.codex/`` | ``install.ps1 -Tool codex`` |
| ``antigravity/global/`` | ``~/.gemini/`` | ``install.ps1 -Tool antigravity`` |

Codex 與 Antigravity 只裝大方向：規範本文（溝通、工作流程、Git、安全）與 skills。權限、沙箱、hook 由各工具自己的設定決定。

Claude Code 的 ``settings.json`` 裡的 ``{{HOME}}`` 由 install.ps1 換成實際的家目錄路徑，``{{PS}}`` 換成這台電腦執行 hook 的 PowerShell（Windows：``powershell.exe``；macOS：``pwsh`` 的完整路徑）。``settings.json`` 是用合併的方式寫入，不會整個覆蓋。

Claude Code 專案層的 hook 指令不需要替換：交給 bash 在執行時挑 ``powershell.exe`` 或 ``pwsh``，同一份設定 Windows 與 macOS 都能用。
"@
Write-TextFile (Join-Path $Dist 'README.md') $readme

# ===== 同步到上一層 repo 的 .claude/（雲端 session 用）=====
# 全部規範、skills、子代理都同步，讓雲端和本機是同樣的開發環境；hooks 不同步（需要 PowerShell，雲端沒有）
# 只在正式 build（沒有 -OutDir）且上一層本身是 git repo 並有 .claude 資料夾時執行（避免 clone 在家目錄時誤寫 ~/.claude）
$parentDir = Split-Path -Parent $Root
$projectClaude = Join-Path $parentDir '.claude'
if (-not $OutDir -and (Test-Path -LiteralPath (Join-Path $parentDir '.git')) -and (Test-Path -LiteralPath $projectClaude)) {
    $map = Get-ProjectSyncMap $Dist $projectClaude
    $stale = @(Get-ProjectSyncStale $projectClaude $map)
    foreach ($f in $stale) { Remove-Item -LiteralPath $f -Force }
    foreach ($to in $map.Keys) {
        $dir = Split-Path -Parent $to
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        Copy-Item -LiteralPath $map[$to] -Destination $to -Force
    }
    # 清掉刪除後變空的資料夾
    foreach ($sub in $ProjectSyncDirs) {
        $d = Join-Path $projectClaude $sub
        if (Test-Path -LiteralPath $d) {
            Get-ChildItem -LiteralPath $d -Recurse -Directory | Sort-Object { $_.FullName.Length } -Descending |
                Where-Object { -not (Get-ChildItem -LiteralPath $_.FullName -Force) } | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force }
        }
    }
    Write-Host ("已同步到 repo 的 .claude/：{0} 個檔案；刪除 {1} 個來源已移除的檔案" -f $map.Count, $stale.Count)
}

$count = (Get-ChildItem $Dist -Recurse -File).Count
Write-Host "build 完成：dist/ 共 $count 個檔案。下一步：執行 scripts/verify.ps1"
