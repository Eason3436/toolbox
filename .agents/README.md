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

檔案都是上游原文，**沒有改過**；專案自己的規則只寫在 `AGENTS.md`，更新上游時直接覆蓋即可。

### 從上游取了哪些檔案

- **apple-design**：取上游給發佈用的 `plugin/skills/apple-design/`（只有 Markdown），加上根目錄的 `LICENSE`、`NOTICE.md`。
  - **沒有收 `references/hig/` 的 123 頁 Apple HIG 原文和 `hig-lookup.md`**：那是 Apple 的文字，MIT 不涵蓋（上游 `NOTICE.md` 也這樣寫），這個 repo 是公開的，不再轉載一份。SKILL.md 本來就有「HIG 頁面不在時」的做法；需要原文時到 Apple 官方頁面讀：`https://developer.apple.com/design/human-interface-guidelines/<頁面名稱>`。
  - 沒有收 `scripts/`（`pull-hig.mjs` 會從 Apple 網站抓資料、`contrast.mjs` 等是上游自己的檢查工具）、`evals/`（`run_evals.py` 會呼叫付費的 Anthropic API）、`.github/`、外掛清單（`.claude-plugin`、`.codex-plugin`）、`.cursorrules`。
- **swiftui-pro**：整個 `swiftui-pro/` 資料夾（含 Codex 用的 `agents/openai.yaml` 與圖示），加上 repo 根目錄的 `LICENSE`（資料夾裡原本沒有授權檔，MIT 要求附上）。
- **de-ai-ui**：`SKILL.md`、`references/`、`LICENSE`。沒收 `README.md`、`PROMPT_通用精简版.md`（給人複製貼上用的提示詞）、`assets/before-after.png`（800 KB 的說明圖，SKILL.md 沒用到）。資料夾用 SKILL.md 的 `name`（`de-ai-ui`），不是 repo 名稱。

## 安全審查（2026-12-17）

- 三個 Skill 的 SKILL.md 與 references 都是設計／程式規範文字，沒有要求執行指令、安裝套件、連網、讀取或傳送金鑰、覆蓋使用者指示的內容。
- 收進來的檔案裡**沒有任何可執行腳本**。上游的腳本（只在 apple-design 的 repo）看過：只用 Node 內建模組；`pull-hig.mjs` 只連 `developer.apple.com`、只寫自己的 references 資料夾；`run_evals.py` 用環境變數裡的 API Key 打 Anthropic API。都沒有收。
- `swiftui-pro/agents/openai.yaml` 只是 Codex 的顯示名稱、圖示與 `allow_implicit_invocation: true`（允許 Codex 自動判斷要不要用）。
- 跟這個專案衝突的地方（字型、圖示庫、Swift 版本、外觀切換等）見 `AGENTS.md` 的「衝突時怎麼辦」。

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
