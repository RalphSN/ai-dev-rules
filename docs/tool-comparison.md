# 三工具功能對照

依據：[research-notes.md](research-notes.md)（2026-10-01 查詢）。以各工具最新版為準。

## 功能對照

| 功能 | Claude Code | Codex | Antigravity |
|---|---|---|---|
| 全域規則 | `~/.claude/CLAUDE.md` + `~/.claude/rules/` | `~/.codex/AGENTS.md` | `~/.gemini/GEMINI.md` |
| 專案規則 | `CLAUDE.md`（可 `@AGENTS.md`）或原生讀 `AGENTS.md` | `AGENTS.md`（git root 往下） | `AGENTS.md` / `GEMINI.md` |
| 條件式規則 | `.claude/rules/` + `paths:` | 不支援 | `.agents/rules/` + `trigger: glob` / `model_decision` |
| 技能 | `.claude/skills/`、`~/.claude/skills/` | `.agents/skills/`、`~/.codex/skills/` | `.agents/skills/`、`~/.gemini/config/skills/` |
| 手動流程 | skill + `disable-model-invocation`，用 `/name` | skill + `allow_implicit_invocation: false`，用 `$name` | skill，用 `/name`（workflows 2026-11-01 棄用） |
| 子代理 | `.claude/agents/*.md` | `.codex/agents/*.toml` | 2.0 有 custom subagents，格式未查證 |
| Hooks | `settings.json` 的 `hooks` | `hooks.json` | `hooks.json`（最外層是自訂名稱） |
| 權限 | `permissions.allow / ask / deny` | permissions profile、`rules/*.rules` | CLI `settings.json` 的 `permissions`；2.0 App 用 UI |
| 大小上限 | 每檔建議 < 200 行 | 合計 32 KiB | 規則每檔 24,000 bytes；always_on 合計 20,000 tokens |
| Hook 依系統切換 | 無專用欄位；shell 形式在 macOS 用 sh、Windows 用 Git Bash | `command`（macOS）+ `commandWindows`（Windows） | 文件沒寫 |

## 這個規範庫怎麼對應

原則：Claude Code 是主力，裝完整設定；Codex 與 Antigravity 只放大方向，權限、沙箱、hook 交給工具自己。

| core 內容 | Claude Code | Codex | Antigravity |
|---|---|---|---|
| 00 溝通、01 工作流程 | `CLAUDE.md` | `AGENTS.md` | `GEMINI.md` |
| 03 Git、05 安全 | `~/.claude/rules/*.md` | 同一份 `AGENTS.md` | 同一份 `GEMINI.md` |
| 02 程式碼品質、04 測試、06 文件 | `~/.claude/rules/*.md` | 不裝 | 不裝 |
| 領域規範 | `domain-*` skills；專案層 `.claude/rules/` | `domain-*` skills | `domain-*` skills |
| skills、workflows | `~/.claude/skills/` | `~/.codex/skills/` | `~/.gemini/config/skills/` |
| 子代理 | `~/.claude/agents/` | 不裝 | 不裝 |
| 擋危險指令與 `.env` | permissions deny / ask + PreToolUse hook | 工具自己的 sandbox 與核准設定 | 工具自己的 UI 權限設定 |
| 自動格式化 | 專案層 PostToolUse 跑 Prettier | 不裝 | 不裝 |

Claude 的 02–06 放在 `rules/` 而不是 `CLAUDE.md`，是為了讓每個檔案都低於 200 行；兩者都是每次載入，效果相同。

## 不支援或有落差的地方與替代做法

| 落差 | 影響 | 替代做法 |
|---|---|---|
| Codex 沒有條件式規則 | 領域規範沒辦法按檔案類型自動載入 | 做成 `domain-*` skills，靠 description 自動判斷，也可以 `$domain-xxx` 手動叫 |
| Claude Code 不讀 `.agents/skills/` | 專案層無法和 Codex / Antigravity 共用 skills 資料夾 | skills 一律裝在全域，三個工具各一份，由 build 產生確保一致 |
| Antigravity workflows 即將棄用 | `.agents/workflows/` 2026-11-01 後不能用 | 6 個 workflow 全部做成 skill |
| Codex、Antigravity 沒有 ai-dev-rules 的 hook | 文字規則沒有約束力 | 在工具自己的權限設定擋破壞性指令與 `.env`（見 README「安裝後要手動做的」） |
| macOS 沒有 Windows PowerShell 5.1 | hook 與腳本要另一個執行環境 | macOS 用 PowerShell 7 跑同一套腳本；腳本同時相容 5.1 與 7 |
| Claude Code 在 Windows 用 Git Bash 跑 shell 形式的 hook | 沒裝 Git Bash 時專案層 hook 不會生效 | install.ps1 在 Windows 找不到 Git Bash 會提醒；全域 hook 用 exec 形式，不受影響 |
