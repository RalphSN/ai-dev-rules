# 由 scripts/build.ps1 產生，請改 ai-dev-rules 的來源（core/、skills/、workflows/、agents/、enforcement/），不要改這裡
# 由 ai-dev-rules 提供。PostToolUse hook：檔案被修改後，用專案自己安裝的 Prettier 格式化。
# 專案沒有安裝 Prettier（node_modules/.bin/prettier）時什麼都不做。
# 只給 Claude Code 用。相容 Windows PowerShell 5.1 與 PowerShell 7（Windows、macOS）。
param(
    # 已安裝的 settings.json 會傳 -Tool claude，保留參數才不會讓舊設定報錯
    [ValidateSet('claude')]
    [string]$Tool = 'claude'
)

$ErrorActionPreference = 'SilentlyContinue'
$Extensions = @('.vue', '.ts', '.tsx', '.js', '.jsx', '.mjs', '.cjs', '.css', '.scss', '.html', '.json', '.md')

function Find-Prettier([string]$file) {
    $dir = Split-Path -Parent $file
    while ($dir) {
        # Windows 用 prettier.cmd；macOS 用 prettier（shell 腳本）
        foreach ($name in 'prettier.cmd', 'prettier') {
            $candidate = Join-Path $dir (Join-Path 'node_modules/.bin' $name)
            if (Test-Path -LiteralPath $candidate) { return $candidate }
        }
        $parent = Split-Path -Parent $dir
        if ($parent -eq $dir) { break }
        $dir = $parent
    }
    return $null
}

try { [Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
$raw = [Console]::In.ReadToEnd()
$raw = $raw.Replace([string][char]0xFEFF, '')
if ([string]::IsNullOrWhiteSpace($raw)) { exit 0 }
try { $data = $raw | ConvertFrom-Json } catch { exit 0 }

$files = New-Object System.Collections.Generic.List[string]
if ($data.tool_input.file_path) {
    $files.Add([string]$data.tool_input.file_path)
}

$cwd = [string]$data.cwd
foreach ($f in $files) {
    $full = $f
    if (-not [System.IO.Path]::IsPathRooted($full) -and $cwd) { $full = Join-Path $cwd $full }
    if (-not (Test-Path -LiteralPath $full)) { continue }
    if ($Extensions -notcontains [System.IO.Path]::GetExtension($full).ToLowerInvariant()) { continue }
    $prettier = Find-Prettier $full
    if ($prettier) { & $prettier --write --log-level warn $full *> $null }
}
exit 0
