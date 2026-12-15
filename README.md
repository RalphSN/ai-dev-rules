# ai-dev-rules

一套開發規範寫一次，由腳本轉成 Claude Code、Codex、Antigravity 三種格式。Windows 與 macOS 都能用。

| 工具 | 裝什麼 |
|---|---|
| Claude Code（主力） | 全部規範、skills、子代理、擋危險指令的 hook、權限設定 |
| Codex、Antigravity | 只有大方向：規範本文（溝通、工作流程、Git、安全）與 skills。權限、沙箱、hook 用工具自己的設定 |

## 3 步安裝

**Windows**：在這個資料夾開 PowerShell（5.1 或 7 都可以），照下面的指令執行。

**macOS**：先裝 PowerShell 7（`brew install powershell`，或從 [PowerShell 官方 GitHub](https://github.com/PowerShell/PowerShell/releases) 下載 `.pkg`），hook 也要靠它執行。之後把下面指令開頭的 `powershell -ExecutionPolicy Bypass -File` 換成 `pwsh`，例如 `pwsh scripts/build.ps1`。安裝也可以用 `sh scripts/install.sh`（加 `-Apply` 才寫入），它會先檢查有沒有 `pwsh`，沒有就告訴你怎麼裝。

1. 產生並檢查：
   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/build.ps1
   powershell -ExecutionPolicy Bypass -File scripts/verify.ps1
   ```
2. 預覽安裝（不會寫入任何檔案）：
   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/install.ps1
   ```
3. 確認清單沒問題後寫入：
   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/install.ps1 -Apply
   ```

只裝一個工具：加 `-Tool claude`、`-Tool codex` 或 `-Tool antigravity`。
被覆寫或合併的舊檔會備份到 `backups/<時間戳>/`。

### Windows 與 macOS 的差異

| 項目 | Windows | macOS |
|---|---|---|
| 執行腳本 | `powershell -ExecutionPolicy Bypass -File scripts/xxx.ps1` | `pwsh scripts/xxx.ps1` |
| hook 用的 PowerShell | 內建的 `powershell.exe`（5.1） | `pwsh`（PowerShell 7） |
| Claude Code 專案層 hook | 需要 Git Bash（裝 Git for Windows 就有） | 系統內建 bash |

- `dist/` 的內容和在哪個系統 build 無關，兩邊 build 出來一模一樣。
- 全域設定（`~/.claude`、`~/.codex`、`~/.gemini`）每台電腦各裝一次，install.ps1 會自動填入這台電腦的 PowerShell 路徑。
- Claude Code 專案層設定可以 commit 進 git 兩邊共用：hook 會在執行時自動挑 `powershell.exe` 或 `pwsh`。

### 安裝後要手動做的

Codex 與 Antigravity 的權限由你在工具裡自己設定，ai-dev-rules 不再裝 hook 或權限檔。舊版裝過的會在下次 install 時自動移除（先備份），你自己加的設定不動。

建議在工具裡至少擋下這幾類（Antigravity 依 2.18 版畫面：Settings → General → Tool Permissions）：
1. 指令：`git push --force`、`git push -f`、`rm -rf`、`Remove-Item -Recurse -Force` 設成 Deny。
2. 檔案：`.env` 的讀寫設成 Deny。
3. Codex：用它自己的 `sandbox_mode` 與核准設定（`/permissions`）。

## 新專案

```powershell
powershell -ExecutionPolicy Bypass -File scripts/new-project.ps1 -List
powershell -ExecutionPolicy Bypass -File scripts/new-project.ps1 -Starter vue3-vite-ts -Target D:\code\my-app
```

macOS：

```bash
pwsh scripts/new-project.ps1 -Starter vue3-vite-ts -Target ~/code/my-app
```

會放進專案：`AGENTS.md`（三工具共用）、`CLAUDE.md`（只有 `@AGENTS.md`）、Claude Code 的 hooks、權限設定與範本指定的領域規則。Codex 與 Antigravity 在專案裡只讀 `AGENTS.md`。已存在的檔案預設略過。

## 怎麼改規則

1. 改來源：`core/`、`core/domains/`、`skills/`、`workflows/`、`agents/`、`enforcement/`。不要改 `dist/`。
2. `scripts/build.ps1` 重新產生 `dist/`。
3. `scripts/verify.ps1` 檢查，失敗會列出檔名與原因。
4. `scripts/install.ps1` 預覽，再加 `-Apply` 寫入。

- 刪除 skill：刪掉 `skills/<名稱>/` 再 build。install 會把家目錄裡我們裝過、但來源已刪除的檔案一併刪掉（只刪有「由 build.ps1 產生」標記的檔案，先備份），你自己放的 skill 不受影響。
- build 會把全部規範、skills、子代理同步到上一層 repo 的 `.claude/`（雲端 session 用）；hooks 不同步。verify 會檢查副本沒有被直接修改、也沒有殘留來源已刪除的檔案。
- 完整的 AI agent 工作說明在上一層 repo 的 `AGENTS.md`。

寫規則的原則：一條規則一句話、可以被檢查。「回答要好」不行，「先給結論，再給理由」可以。

程式碼註解預設繁體中文。想改成英文：改 `core/02-code-quality.md` 的「註解」一節，再 build。

## 什麼時候該更新

- AI 第二次犯同一個錯：把正確做法寫成一條可檢查的規則；能用設定擋的，加到 `enforcement/`。
- 工具改版：重查 `docs/research-notes.md` 列的官方文件，路徑或上限變了就改 `scripts/build.ps1` 和 `verify.ps1`。
- 偏好改變：直接改 `core/`，在 `CHANGELOG.md` 記一筆。
- 規則沒人遵守：檔案可能太長，先刪掉 AI 本來就會做對的規則。

## 檔案樹

```
ai-dev-rules/
├── README.md、CHANGELOG.md、.gitattributes
├── docs/
│   ├── research-notes.md     研究結果與來源
│   └── tool-comparison.md    三工具功能對照與落差
├── core/                     規範內容，唯一來源
│   ├── 00-communication.md … 06-documentation.md
│   └── domains/              7 個領域，frontmatter 寫 globs 與 description
├── skills/                   13 個 skills（Agent Skills 格式）
├── workflows/                6 個手動流程，build 成只能手動呼叫的 skill
├── agents/                   子代理（independent-reviewer，只裝到 Claude Code）
├── enforcement/              Claude Code 的 hook 腳本、權限設定、hook 測試案例
├── templates/project-starters/  6 個專案範本（AGENTS.md + starter.json）
├── dist/                     build 產生，不要手改
│   ├── claude-code/{global,project}/
│   ├── codex/global/         AGENTS.md + skills
│   └── antigravity/global/   GEMINI.md + skills
├── scripts/
│   ├── build.ps1、verify.ps1、install.ps1、new-project.ps1
│   └── lib/common.ps1
└── backups/                  install 的備份（不進版控）
```

和原始規劃相比多了三個資料夾：
- `enforcement/`：Claude Code 的 hook 與權限設定，和規範內容分開放。
- `agents/`：子代理也是單一來源，build 成 Claude 的 `.md`。
- `backups/`：install 的備份放在這個資料夾，不放進家目錄。

## 設計判斷

- 以三個工具的最新版為準，路徑與上限見 `docs/research-notes.md`。
- 原本的 `code-review` skill 改名 `rules-review`、`/review` 改名 `/review-changes`，避開 Claude Code 內建指令。
- 領域規範在全域一律做成 `domain-*` skill。官方文件沒寫清楚 `~/.claude/rules/` 裡的 `paths:` 會怎麼處理，做成 skill 比較保險。
- Antigravity 的 workflows 全部做成 skill，因為 2026-11-01 起 workflows 棄用。
- Codex 與 Antigravity 只放大方向（規範本文與 skills）：權限、沙箱、hook 的細節各工具差很多、改版也快，交給工具自己的設定比較不會壞（Antigravity hook 曾因 `decision` 必填而擋下所有指令）。
- 專案 `CLAUDE.md` 只放 `@AGENTS.md`。新版 Claude Code 雖然會直接讀 `AGENTS.md`，但專案一有 `CLAUDE.local.md` 就不讀了；用 import 兩種情況都有效，而且不會重複載入。
- 腳本相容 Windows PowerShell 5.1：Windows 那台電腦沒有安裝 PowerShell 7。macOS 用 PowerShell 7 跑同一套腳本，不另外維護 bash 版本。
- 路徑一律用 `/` 組合：Windows 也接受 `/`，macOS 不接受 `\`。
- `verify.ps1` 重新 build 到暫存資料夾比對內容，不比修改時間：git clone 或在兩台電腦間同步後，修改時間不可靠。
- `.gitattributes` 固定行尾（`.ps1` 用 CRLF，其他 LF），兩個系統 build 完都不會出現只有行尾不同的差異。
