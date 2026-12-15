<#
.SYNOPSIS
  把 dist/ 安裝到全域設定資料夾或指定專案。預設只列出會做什麼（DryRun），加 -Apply 才寫入。
.DESCRIPTION
  - 覆寫或合併前，舊檔會備份到 backups/<時間戳>/。
  - Claude Code 的 settings.json 用合併的方式寫入：保留你原本的設定，只加入或更新 ai-dev-rules 的項目。
  - Codex 與 Antigravity 只裝規範本文與 skills。舊版裝過的 hook、權限、rules 會自動移除（先備份），你自己加的設定不動。
  - hook 在 Windows 用 powershell.exe，在 macOS 用 pwsh（PowerShell 7）；設定檔裡的 {{PS}} 依這台電腦替換。
  相容 Windows PowerShell 5.1 與 PowerShell 7（Windows、macOS）。
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts/install.ps1
  （Windows：列出安裝到三個工具全域會做的事）
.EXAMPLE
  pwsh scripts/install.ps1
  （macOS：同上）
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts/install.ps1 -Tool claude -Apply
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts/install.ps1 -Scope project -Target D:\code\my-app -Domains web-frontend -Apply
#>
[CmdletBinding()]
param(
    [ValidateSet('claude', 'codex', 'antigravity', 'all')]
    [string]$Tool = 'all',

    [ValidateSet('global', 'project')]
    [string]$Scope = 'global',

    # -Scope project 時必填：專案根目錄
    [string]$Target,

    # -Scope project 時要安裝的領域規則；預設為有檔案類型對應的領域（web-frontend、game-dev）
    [string[]]$Domains,

    # 明確指定只預覽（預設行為）
    [switch]$DryRun,

    # 真的寫入
    [switch]$Apply,

    # 家目錄；測試時可指到暫存資料夾
    [string]$HomeDir = $HOME,

    # 執行 hook 的 PowerShell，用來替換設定檔裡的 {{PS}}。
    # 預設：Windows 用 powershell.exe；macOS 用 pwsh 的完整路徑（桌面 App 的 PATH 常常找不到 pwsh）
    [string]$PowerShellExe
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib/common.ps1')

if ($DryRun -and $Apply) { throw '-DryRun 和 -Apply 不能同時使用。' }
$Root = Get-RepoRoot
$Dist = Join-Path $Root 'dist'
if (-not (Test-Path -LiteralPath (Join-Path $Dist 'README.md'))) { throw '找不到 dist/，先執行 scripts/build.ps1。' }
if ($Scope -eq 'project') {
    if (-not $Target) { throw '-Scope project 需要 -Target <專案路徑>。' }
    if (-not (Test-Path -LiteralPath $Target)) { throw "找不到專案資料夾：$Target" }
    $Target = (Resolve-Path -LiteralPath $Target).Path
}
if (-not $Domains -or $Domains.Count -eq 0) { $Domains = @('web-frontend', 'game-dev') }
$HomeDir = (Resolve-Path -LiteralPath $HomeDir).Path
$HomeSlash = $HomeDir.Replace('\', '/')
if (-not $PowerShellExe) {
    if (Test-IsWindows) { $PowerShellExe = 'powershell.exe' }
    else {
        $found = Get-Command pwsh -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($found) { $PowerShellExe = $found.Source }
        else { $PowerShellExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName }
    }
}
$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$BackupRoot = Join-Path $Root "backups/$Stamp"
$Tools = @('claude', 'codex', 'antigravity')
if ($Tool -ne 'all') { $Tools = @($Tool) }
$OurHookScripts = 'block-dangerous.ps1', 'format-on-edit.ps1'

$Actions = New-Object System.Collections.Generic.List[object]
$BuildMarker = '由 scripts/build.ps1 產生'

function Add-Action([string]$Kind, [string]$Source, [string]$Dest, [string]$Label) {
    $Actions.Add([pscustomobject]@{ Kind = $Kind; Source = $Source; Dest = $Dest; Label = $Label; Status = ''; NewText = $null })
}

function Add-CopyTree([string]$SourceDir, [string]$DestDir, [string]$Label) {
    if (-not (Test-Path -LiteralPath $SourceDir)) { return }
    foreach ($f in Get-ChildItem -LiteralPath $SourceDir -Recurse -File) {
        $rel = Get-RelativePath $SourceDir $f.FullName
        Add-Action 'copy' $f.FullName (Join-Path $DestDir $rel) $Label
    }
}

function Add-LegacyCleanup([string]$Kind, [string]$Dest, [string]$Label) {
    # 舊版合併進設定檔的項目：檔案存在才處理，內容沒變就顯示「不變」
    if (Test-Path -LiteralPath $Dest) { Add-Action $Kind '' $Dest $Label }
}

function Add-StaleRemovals([string]$SourceDir, [string]$DestDir, [string]$Label) {
    # 來源已經刪掉、但家目錄還留著的舊檔：只處理開頭有 build.ps1 產生標記的檔案（我們裝的），使用者自己放的不碰
    # SourceDir 不存在時，DestDir 裡有標記的檔案全部列為刪除（用來清掉舊版裝的 hook、rules）
    if (-not (Test-Path -LiteralPath $DestDir)) { return }
    foreach ($f in Get-ChildItem -LiteralPath $DestDir -Recurse -File) {
        $rel = Get-RelativePath $DestDir $f.FullName
        if (Test-Path -LiteralPath (Join-Path $SourceDir $rel)) { continue }
        $head = ''
        try { $head = Read-TextFile $f.FullName } catch { continue }
        if ($head.Length -gt 1500) { $head = $head.Substring(0, 1500) }
        if ($head -like "*$BuildMarker*") { Add-Action 'remove' '' $f.FullName $Label }
    }
}

# ---------- JSON 合併 ----------

function ConvertTo-Tree($Value) {
    # PSCustomObject 轉成 ordered hashtable，方便合併；陣列用 , 保留，避免被攤平
    if ($null -eq $Value) { return $null }
    if ($Value -is [string] -or $Value -is [bool] -or $Value -is [ValueType]) { return $Value }
    if ($Value -is [System.Collections.IDictionary]) {
        $h = [ordered]@{}
        foreach ($k in $Value.Keys) { $h[[string]$k] = ConvertTo-Tree $Value[$k] }
        return $h
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $list = @(foreach ($i in $Value) { , (ConvertTo-Tree $i) })
        return , $list
    }
    $h = [ordered]@{}
    foreach ($p in $Value.PSObject.Properties) { $h[$p.Name] = ConvertTo-Tree $p.Value }
    return $h
}

function Read-JsonTree([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return [ordered]@{} }
    $t = Read-TextFile $Path
    if ([string]::IsNullOrWhiteSpace($t)) { return [ordered]@{} }
    try { return ConvertTo-Tree ($t | ConvertFrom-Json) } catch { throw "無法解析 JSON：$Path。請先修正這個檔案。" }
}

function Merge-UniqueList($Existing, $Incoming) {
    $out = New-Object System.Collections.ArrayList
    foreach ($x in @($Existing) + @($Incoming)) {
        if ($null -ne $x -and -not $out.Contains($x)) { [void]$out.Add($x) }
    }
    return , $out.ToArray()
}

function Test-OurHookGroup($Group) {
    $text = ConvertTo-PrettyJson $Group
    foreach ($s in $OurHookScripts) { if ($text -like "*$s*") { return $true } }
    return $false
}

function Merge-HookEvents($ExistingHooks, $IncomingHooks) {
    # 每個事件：移除舊的 ai-dev-rules 項目，再加上新的
    $result = [ordered]@{}
    if ($ExistingHooks) { foreach ($k in $ExistingHooks.Keys) { $result[$k] = $ExistingHooks[$k] } }
    foreach ($evt in $IncomingHooks.Keys) {
        $kept = @()
        if ($result.Contains($evt)) { $kept = @($result[$evt] | Where-Object { -not (Test-OurHookGroup $_) }) }
        $result[$evt] = @($kept) + @($IncomingHooks[$evt])
    }
    return $result
}

function Merge-Permissions($Existing, $Incoming) {
    $p = [ordered]@{}
    if ($Existing) { foreach ($k in $Existing.Keys) { $p[$k] = $Existing[$k] } }
    foreach ($k in $Incoming.Keys) { $p[$k] = Merge-UniqueList $p[$k] $Incoming[$k] }
    return $p
}

function Get-MergedJsonText([string]$Kind, [string]$Source, [string]$Dest) {
    $incomingText = (Read-TextFile $Source).Replace('{{HOME}}', $HomeSlash).Replace('{{PS}}', $PowerShellExe)
    $new = ConvertTo-Tree ($incomingText | ConvertFrom-Json)
    $old = Read-JsonTree $Dest
    switch ($Kind) {
        'merge-claude' {
            if (-not $old.Contains('$schema')) { $old.Insert(0, '$schema', $new['$schema']) }
            $old['permissions'] = Merge-Permissions $old['permissions'] $new['permissions']
            $old['hooks'] = Merge-HookEvents $old['hooks'] $new['hooks']
        }
    }
    return (ConvertTo-PrettyJson $old) + "`n"
}

# ---------- 移除舊版裝的設定 ----------
# 舊版會替 Codex 與 Antigravity 裝權限與 hook；現在交給工具自己的設定，安裝時把那些項目拿掉

# 舊版 enforcement/antigravity-permissions.json 的內容，只用來從 antigravity-cli/settings.json 移除
$LegacyAgPermissions = [ordered]@{
    deny = @('read_file(.env)', 'read_file(.env.local)', 'read_file(.env.production)', 'read_file(.env.development)',
        'write_file(.env)', 'write_file(.git/)', 'command(regex:git\s+push\s+.*(--force|-f\b).*)',
        'command(regex:rm\s+-(rf|fr)\b.*)', 'command(regex:Remove-Item\s+.*-Recurse.*-Force.*)')
    ask  = @('command(regex:git\s+push\b.*)', 'command(regex:git\s+reset\s+--hard.*)', 'command(regex:git\s+clean\b.*)')
}

function Get-CleanedJsonText([string]$Kind, [string]$Dest) {
    $old = Read-JsonTree $Dest
    switch ($Kind) {
        'unmerge-hooks' {
            # Codex hooks.json：每個事件拿掉我們的 hook，事件空了就整個拿掉
            if ($old['hooks']) {
                $hooks = [ordered]@{}
                foreach ($evt in $old['hooks'].Keys) {
                    $kept = @($old['hooks'][$evt] | Where-Object { -not (Test-OurHookGroup $_) })
                    if ($kept.Count -gt 0) { $hooks[$evt] = $kept }
                }
                $old['hooks'] = $hooks
            }
            if ($old['description'] -eq 'ai-dev-rules hooks') { $old.Remove('description') }
        }
        'remove-ag-hooks' { if ($old.Contains('ai-dev-rules')) { $old.Remove('ai-dev-rules') } }
        'remove-ag-permissions' {
            $perm = $old['permissions']
            if ($perm) {
                foreach ($k in $LegacyAgPermissions.Keys) {
                    if ($perm.Contains($k)) { $perm[$k] = @(@($perm[$k]) | Where-Object { $LegacyAgPermissions[$k] -notcontains $_ }) }
                }
            }
        }
    }
    return (ConvertTo-PrettyJson $old) + "`n"
}

function Get-CleanedCodexToml([string]$Dest) {
    # 拿掉舊版 -IncludeCodexPermissions 加入的區塊
    $old = (Read-TextFile $Dest) -replace "`r`n", "`n"
    $new = [regex]::Replace($old, '(?s)# >>> ai-dev-rules.*?# <<< ai-dev-rules\n?\n?', '')
    if ($new -eq $old) { return $old }
    return ([regex]::Replace($new, "\n{3,}", "`n`n")).TrimEnd("`n") + "`n"
}

# ---------- 規劃 ----------

if ($Scope -eq 'global') {
    foreach ($t in $Tools) {
        switch ($t) {
            'claude' {
                $src = Join-Path $Dist 'claude-code/global'; $dst = Join-Path $HomeDir '.claude'
                Add-Action 'copy' (Join-Path $src 'CLAUDE.md') (Join-Path $dst 'CLAUDE.md') 'claude'
                foreach ($sub in 'rules', 'skills', 'agents', 'hooks') { Add-CopyTree (Join-Path $src $sub) (Join-Path $dst $sub) 'claude' }
                foreach ($sub in 'rules', 'skills', 'agents') { Add-StaleRemovals (Join-Path $src $sub) (Join-Path $dst $sub) 'claude' }
                Add-Action 'merge-claude' (Join-Path $src 'settings.json') (Join-Path $dst 'settings.json') 'claude'
            }
            'codex' {
                $src = Join-Path $Dist 'codex/global'; $dst = Join-Path $HomeDir '.codex'
                Add-Action 'copy' (Join-Path $src 'AGENTS.md') (Join-Path $dst 'AGENTS.md') 'codex'
                Add-CopyTree (Join-Path $src 'skills') (Join-Path $dst 'skills') 'codex'
                # rules、agents、hooks 的來源已不存在，裡面有 build 標記的舊檔會全部列為刪除
                foreach ($sub in 'skills', 'rules', 'agents', 'hooks') { Add-StaleRemovals (Join-Path $src $sub) (Join-Path $dst $sub) 'codex' }
                Add-LegacyCleanup 'unmerge-hooks' (Join-Path $dst 'hooks.json') 'codex'
                Add-LegacyCleanup 'codex-toml-clean' (Join-Path $dst 'config.toml') 'codex'
            }
            'antigravity' {
                $src = Join-Path $Dist 'antigravity/global'; $dst = Join-Path $HomeDir '.gemini'
                Add-Action 'copy' (Join-Path $src 'GEMINI.md') (Join-Path $dst 'GEMINI.md') 'antigravity'
                Add-CopyTree (Join-Path $src 'config/skills') (Join-Path $dst 'config/skills') 'antigravity'
                foreach ($sub in 'config/skills', 'config/hooks') { Add-StaleRemovals (Join-Path $src $sub) (Join-Path $dst $sub) 'antigravity' }
                Add-LegacyCleanup 'remove-ag-hooks' (Join-Path $dst 'config/hooks.json') 'antigravity'
                Add-LegacyCleanup 'remove-ag-permissions' (Join-Path $dst 'antigravity-cli/settings.json') 'antigravity'
            }
        }
    }
} else {
    foreach ($t in $Tools) {
        switch ($t) {
            'claude' {
                $src = Join-Path $Dist 'claude-code/project'
                if (Test-Path -LiteralPath (Join-Path $Target 'AGENTS.md')) {
                    Add-Action 'copy' (Join-Path $src 'CLAUDE.md') (Join-Path $Target 'CLAUDE.md') 'claude'
                } else {
                    Write-Host '專案沒有 AGENTS.md，略過 CLAUDE.md（它只負責 @AGENTS.md）。' -ForegroundColor Yellow
                }
                Add-CopyTree (Join-Path $src '.claude/hooks') (Join-Path $Target '.claude/hooks') 'claude'
                foreach ($d in $Domains) { Add-Action 'copy' (Join-Path $src ".claude/rules/$d.md") (Join-Path $Target ".claude/rules/$d.md") 'claude' }
                Add-Action 'merge-claude' (Join-Path $src '.claude/settings.json') (Join-Path $Target '.claude/settings.json') 'claude'
            }
            # Codex 與 Antigravity 專案層只靠專案的 AGENTS.md；這裡只清掉舊版裝過的 hook 與 rules
            'codex' {
                $none = Join-Path $Dist 'codex/project'
                foreach ($sub in '.codex/rules', '.codex/hooks') { Add-StaleRemovals $none (Join-Path $Target $sub) 'codex' }
                Add-LegacyCleanup 'unmerge-hooks' (Join-Path $Target '.codex/hooks.json') 'codex'
            }
            'antigravity' {
                $none = Join-Path $Dist 'antigravity/project'
                foreach ($sub in '.agents/rules', '.agents/hooks') { Add-StaleRemovals $none (Join-Path $Target $sub) 'antigravity' }
                Add-LegacyCleanup 'remove-ag-hooks' (Join-Path $Target '.agents/hooks.json') 'antigravity'
            }
        }
    }
}

# ---------- 計算每個動作的結果 ----------

foreach ($a in $Actions) {
    if ($a.Kind -eq 'remove') { $a.Status = '刪除（先備份；來源已移除）'; continue }
    $isCleanup = $a.Kind -in 'unmerge-hooks', 'remove-ag-hooks', 'remove-ag-permissions', 'codex-toml-clean'
    if (-not $isCleanup -and -not (Test-Path -LiteralPath $a.Source)) { throw "dist 裡找不到 $($a.Source)，先重跑 build.ps1。" }
    if ($a.Kind -eq 'copy') { $a.NewText = Read-TextFile $a.Source }
    elseif ($a.Kind -eq 'codex-toml-clean') { $a.NewText = Get-CleanedCodexToml $a.Dest }
    elseif ($isCleanup) { $a.NewText = Get-CleanedJsonText $a.Kind $a.Dest }
    else { $a.NewText = Get-MergedJsonText $a.Kind $a.Source $a.Dest }
    if (-not (Test-Path -LiteralPath $a.Dest)) { $a.Status = '新增' }
    else {
        $old = (Read-TextFile $a.Dest) -replace "`r`n", "`n"
        $new = $a.NewText -replace "`r`n", "`n"
        if ($old -eq $new) { $a.Status = '不變' }
        elseif ($a.Kind -eq 'copy') { $a.Status = '覆寫（先備份）' }
        elseif ($isCleanup) { $a.Status = '移除舊版 ai-dev-rules 項目（先備份）' }
        else { $a.Status = '合併（先備份）' }
    }
}

# ---------- 輸出 ----------

$baseDir = $HomeDir
if ($Scope -eq 'project') { $baseDir = $Target }
$mode = '預覽（沒有寫入任何檔案）'
if ($Apply) { $mode = '寫入' }
Write-Host "install：$Scope / $($Tools -join ', ') / $mode"
Write-Host "目標：$baseDir"
Write-Host "hook 使用的 PowerShell：$PowerShellExe"
Write-Host ''

# hook 的執行環境：缺了不會報錯，只是 hook 不會生效，所以先提醒
if (Test-IsWindows) {
    if ($Scope -eq 'project' -and $Tools -contains 'claude') {
        $gitBash = $env:CLAUDE_CODE_GIT_BASH_PATH
        if (-not $gitBash) {
            $git = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($git) { $gitBash = Join-Path (Split-Path -Parent (Split-Path -Parent $git.Source)) 'bin/bash.exe' }
        }
        if (-not $gitBash -or -not (Test-Path -LiteralPath $gitBash)) {
            Write-Host '注意：找不到 Git Bash。Claude Code 專案層 hook 交給 bash 執行（才能和 macOS 共用設定），請先安裝 Git for Windows。' -ForegroundColor Yellow
        }
    }
} elseif (-not (Get-Command $PowerShellExe -ErrorAction SilentlyContinue)) {
    Write-Host "注意：找不到 $PowerShellExe。hook 需要 PowerShell 7，請先安裝（例如 brew install powershell）。" -ForegroundColor Yellow
} elseif ($PowerShellExe -like "$([System.IO.Path]::GetTempPath().TrimEnd('/'))*") {
    Write-Host "注意：$PowerShellExe 在暫存資料夾，之後可能被刪掉。建議安裝 PowerShell 7 後再裝一次，或用 -PowerShellExe 指定。" -ForegroundColor Yellow
}

$changed = @($Actions | Where-Object { $_.Status -ne '不變' })
foreach ($group in ($Actions | Group-Object Status)) {
    Write-Host ("{0}：{1} 個檔案" -f $group.Name, $group.Count)
}
Write-Host ''
foreach ($a in $changed) {
    $shown = $a.Dest
    if ($shown.StartsWith($baseDir)) { $shown = '~' + $shown.Substring($baseDir.Length) }
    if ($Scope -eq 'project') { $shown = '.' + $shown.Substring(1) }
    Write-Host ("  [{0}] {1}" -f $a.Status, $shown)
}

if (-not $Apply) {
    Write-Host ''
    Write-Host '這是預覽。確認沒問題後，加上 -Apply 再執行一次才會寫入。' -ForegroundColor Yellow
    exit 0
}

foreach ($a in $changed) {
    if (Test-Path -LiteralPath $a.Dest) {
        $rel = Get-RelativePath $baseDir $a.Dest
        $backup = Join-Path (Join-Path $BackupRoot "$Scope-$($a.Label)") $rel
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $backup) | Out-Null
        Copy-Item -LiteralPath $a.Dest -Destination $backup -Force
    }
    if ($a.Kind -eq 'remove') {
        Remove-Item -LiteralPath $a.Dest -Force
        # 往上清掉變空的資料夾（停在工具的根資料夾之前）
        $dir = Split-Path -Parent $a.Dest
        while ($dir -and $dir.Length -gt $baseDir.Length + 10 -and (Test-Path -LiteralPath $dir) -and -not (Get-ChildItem -LiteralPath $dir -Force)) {
            Remove-Item -LiteralPath $dir -Force
            $dir = Split-Path -Parent $dir
        }
        continue
    }
    Write-TextFile $a.Dest $a.NewText
}

Write-Host ''
Write-Host ("完成：寫入 {0} 個檔案。" -f $changed.Count) -ForegroundColor Green
if (Test-Path -LiteralPath $BackupRoot) { Write-Host "舊檔備份在：$BackupRoot" }
