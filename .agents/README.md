# 專案層級 Agent Skills

這個資料夾放這個 repo 共用的 Agent Skills。**只有一份原始檔：`.agents/skills/<名稱>/`**，各家 AI 這樣讀：

| 工具 | 讀哪裡 | 怎麼接上 |
|---|---|---|
| Codex（CLI／App／雲端） | `.agents/skills/`（從工作目錄往上找到 repo 根目錄） | 原生支援，不用設定 |
| Antigravity（App／CLI） | `.agents/skills/`（舊版的 `.agent/skills/` 也相容） | 原生支援，不用設定 |
| Claude Code（本機／雲端） | `.claude/skills/` | `.claude/skills/<名稱>` 是指向 `../../.agents/skills/<名稱>` 的相對符號連結 |

使用規則（什麼時候讀、衝突時誰優先）只寫在根目錄的 `AGENTS.md`；`CLAUDE.md`、`GEMINI.md` 用 `@AGENTS.md` 引用它，不另寫一份。

## 已安裝

| Skill（資料夾＝`name`） | 來源 | 釘選的 commit | 授權 | 用途 |
|---|---|---|---|---|
| `apple-design` | [dickwu/apple-design-skill](https://github.com/dickwu/apple-design-skill) | `eb3fb3a0dccdd957c53a48a28c258cd9163d942b`（2026-12-15） | MIT（© 2026 Peilin Wu）；見 `apple-design/LICENSE`、`NOTICE.md` | 以 Apple HIG 審查／改善介面 |
| `swiftui-pro` | [twostraws/swiftui-agent-skill](https://github.com/twostraws/swiftui-agent-skill) | `f2920b63995263f57b3e198674e89a602efba6d2`（2026-10-26） | MIT（© 2026 Paul Hudson）；見 `swiftui-pro/LICENSE` | SwiftUI／Swift 程式審查 |
| `de-ai-ui` | [tinydesign-wq/chris-skills](https://github.com/tinydesign-wq/chris-skills) | `16a248fb9cab6c9ebb033fe638c5f867304c4d50`（2026-12-09） | MIT（© 2026 吴哲轩Chris）；見 `de-ai-ui/LICENSE` | 去除 AI 生成介面的廉價感（主要針對網頁、Figma） |
| `impeccable` | [pbakaus/impeccable](https://github.com/pbakaus/impeccable) | release tag `skill-v4.13.19`＝`6df22262fda8ad18dafced5b4f5ab5c77c5250e3`（2026-12-16；Skill 4.13.19、引擎 0.1.54） | Apache-2.0；見 `impeccable/LICENSE`、`NOTICE.md` | 設計審查（critique／audit）、改善既有介面、無障礙；以網頁為主，有 iOS 原生版參考 |

檔案都是上游原文，**沒有改過**（`impeccable/scripts/` 例外地收了上游的可執行腳本，見下面的審查）；專案自己的規則只寫在 `AGENTS.md`，更新上游時直接覆蓋即可。

### 從上游取了哪些檔案

- **apple-design**：取上游給發佈用的 `plugin/skills/apple-design/`（只有 Markdown），加上根目錄的 `LICENSE`、`NOTICE.md`。
  - **沒有收 `references/hig/` 的 123 頁 Apple HIG 原文和 `hig-lookup.md`**：那是 Apple 的文字，MIT 不涵蓋（上游 `NOTICE.md` 也這樣寫），這個 repo 是公開的，不再轉載一份。SKILL.md 本來就有「HIG 頁面不在時」的做法；需要原文時到 Apple 官方頁面讀：`https://developer.apple.com/design/human-interface-guidelines/<頁面名稱>`。
  - 沒有收 `scripts/`（`pull-hig.mjs` 會從 Apple 網站抓資料、`contrast.mjs` 等是上游自己的檢查工具）、`evals/`（`run_evals.py` 會呼叫付費的 Anthropic API）、`.github/`、外掛清單（`.claude-plugin`、`.codex-plugin`）、`.cursorrules`。
- **swiftui-pro**：整個 `swiftui-pro/` 資料夾（含 Codex 用的 `agents/openai.yaml` 與圖示），加上 repo 根目錄的 `LICENSE`（資料夾裡原本沒有授權檔，MIT 要求附上）。
- **impeccable**：取 release tag `skill-v4.13.19` 裡 repo 根目錄的 `.agents/skills/impeccable/`（上游給 Codex 等讀 `.agents/` 工具的建置版，68 個檔案、約 2.4 MB），加上 repo 根目錄的 `LICENSE`（Apache-2.0）、`NOTICE.md`。
  - 選這一份：它裡面的指令路徑都寫 `.agents/skills/impeccable/scripts/impeccable`，正好是這個 repo 的位置，Claude Code 經符號連結、Codex、Antigravity 讀同一份都能用。上游的 `.claude/`、`.agent/` 版只差路徑和指令寫法（`/impeccable` 對 `$impeccable`），不另收。
  - 用 release tag 不用 `main`：`main`（`e27f603`，2026-12-18）裡提交的建置版還停在 4.13.16／引擎 0.1.51。
  - 沒收：`npx impeccable install` 會裝的 hook（`.claude/settings.json`，每次編輯自動跑）和 subagent（`.claude/agents/`）、CLI／npm 套件、瀏覽器擴充、Rust 原始碼（`crates/`）、測試、其他工具的建置版。
- **de-ai-ui**：`SKILL.md`、`references/`、`LICENSE`。沒收 `README.md`、`PROMPT_通用精简版.md`（給人複製貼上用的提示詞）、`assets/before-after.png`（800 KB 的說明圖，SKILL.md 沒用到）。資料夾用 SKILL.md 的 `name`（`de-ai-ui`），不是 repo 名稱。

## 安全審查（2026-12-17）

- apple-design、swiftui-pro、de-ai-ui 三個 Skill 的 SKILL.md 與 references 都是設計／程式規範文字，沒有要求執行指令、安裝套件、連網、讀取或傳送金鑰、覆蓋使用者指示的內容。
- 這三個收進來的檔案裡**沒有任何可執行腳本**。上游的腳本（只在 apple-design 的 repo）看過：只用 Node 內建模組；`pull-hig.mjs` 只連 `developer.apple.com`、只寫自己的 references 資料夾；`run_evals.py` 用環境變數裡的 API Key 打 Anthropic API。都沒有收。
- `swiftui-pro/agents/openai.yaml` 只是 Codex 的顯示名稱、圖示與 `allow_implicit_invocation: true`（允許 Codex 自動判斷要不要用）。
- 跟這個專案衝突的地方（字型、圖示庫、Swift 版本、外觀切換等）見 `AGENTS.md` 的「衝突時怎麼辦」。

### impeccable（2026-12-18）

前三個 Skill 只有文字；這個 Skill 要跑上游的程式才完整，所以收了 `scripts/`。審查結果：

- **`scripts/impeccable`（POSIX sh）、`impeccable.cmd`（Windows）**：啟動器，本身不做設計工作，只找並執行引擎（Rust 寫的單一執行檔，不在 repo 裡）。順序：`$IMPECCABLE_BIN` → Skill 旁的 `scripts/bin/`（已 gitignore）→ `~/.impeccable/bin/` → PATH。都沒有時用 curl／wget 從 `https://github.com/pbakaus/impeccable/releases/download/engine-v0.1.54/<平台>` 下載到 `~/.impeccable/bin/0.1.54/`，**下載前先查 `scripts/engine-checksums.txt` 有沒有那個平台的 SHA-256，沒有就拒絕；下載後比對不符就刪掉**（`IMPECCABLE_DOWNLOAD_BASE` 改來源也一樣要比對）。不用 sudo、不改 shell 設定、不寫專案以外的地方（只有 `~/.impeccable/`）。
- **引擎的網路行為**（上游 README「Telemetry」）：每天檢查一次新版（`IMPECCABLE_NO_UPDATE_CHECK=1` 關掉）；做新設計時從 `impeccable.style` 抓視覺方向目錄，第一次會先問要不要匿名回報選了哪個方向（telemetry），沒回答前不送任何東西；專案名稱、檔案、程式碼、`PRODUCT.md` 不會送出。`IMPECCABLE_OFFLINE=1` 關掉所有連網，`DO_NOT_TRACK=1` 關 telemetry。引擎二進位檔沒有逐行審查，來源是上游 release CI 建置的 Apache-2.0 原始碼。
- **`live-browser*.js`、`modern-screenshot.umd.js`**：`live` 模式注入使用者本機 dev server 頁面的腳本，只連 `localhost` 的 live 伺服器；`modern-screenshot` 是 qq15725/modern-screenshot（MIT）的壓縮版，用來截頁面。這個 repo 沒有網頁 dev server，用不到。
- **其他資料**：`data/font-index.json`（字型資料）、`command-metadata.json`、`VERSION`、`engine-checksums.txt` 都是資料，不會執行。`agents/*.toml` 是 Codex 的 subagent 定義（審查者、文件撰寫者等的提示詞），`agents/openai.yaml` 是 Codex 的顯示名稱；沒有要求讀金鑰、連外或繞過使用者指示的內容。
- **授權**：Apache-2.0，`LICENSE`、`NOTICE.md` 原樣附上（`NOTICE.md` 說 `reference/ios.md`、`android.md` 改寫自 ehmo/platform-design-skills，MIT）。
- **實測**（2026-12-18，Linux 沙盒，`HOME` 指到暫存資料夾）：第一次執行下載引擎 0.1.54，SHA-256 跟 `engine-checksums.txt` 一致；`engine-probe` 回 `impeccable-engine 0.1.54`；對測試用 HTML 跑 `detect` 抓到 `overused-font`、`skipped-heading`；`context` 正常回報、沒有寫任何檔案。Claude Code 經 `.claude/skills/impeccable` 符號連結有載入 `impeccable`。
- **不做的事**：不跑 `npx impeccable install`／`update`、`hooks on`（會全域安裝或改 Claude Code、Codex 的設定，hook 在每次編輯都會執行）。使用規則見 `AGENTS.md`。

## 更新或新增 Skill

1. 在暫存資料夾 clone 上游，看過 diff（特別是新加的腳本和指令）再複製同樣那幾個檔案過來，覆蓋 `.agents/skills/<名稱>/`。
2. 更新上面表格的 commit 與日期。
3. 新增 Skill：放 `.agents/skills/<名稱>/`（資料夾名稱＝SKILL.md 的 `name`），再建 Claude Code 用的連結：
   ```sh
   ln -s ../../.agents/skills/<名稱> .claude/skills/<名稱>
   ```
   並把觸發時機加進 `AGENTS.md` 的 Skill 表格（`CLAUDE.md`、`GEMINI.md` 引用它，不用改）。
4. 不要直接改上游檔案；要客製化就寫在 `AGENTS.md` 的規則裡。不要用 `npx skills add` 之類的全域安裝。

## Windows 注意

`.claude/skills/*` 是符號連結。Windows 上 git 預設把符號連結 checkout 成純文字檔，Claude Code 就找不到這些 Skill（Codex、Antigravity 讀 `.agents/skills/` 不受影響）。在 Windows 用 Claude Code 前先開「開發人員模式」，再：

```sh
git config core.symlinks true
git checkout -- .claude/skills
```

即使連結壞了，`AGENTS.md`（`CLAUDE.md` 會引用）也寫了每個 Skill 在 `.agents/skills/` 的完整路徑，Claude 仍會直接去讀。
