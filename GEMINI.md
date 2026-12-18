# GEMINI.md

@AGENTS.md

上面那行是 Gemini CLI 的引入語法，會把 `AGENTS.md` 整份載入。Antigravity 不展開 `@AGENTS.md`，而是自己載入根目錄的 `AGENTS.md` 和這份檔案，每個檔案只讀前 24,000 bytes（所以 `AGENTS.md` 要在 22,000 bytes 以下，見 `docs/adr/0001-agents-md-single-source.md`）。如果沒看到它的內容，**先讀根目錄的 `AGENTS.md`**：所有 AI 共用的規範（開發流程、搜尋現有實作、品質檢查、Agent Skills、建置與發佈、限制、AI Hub 協作）只寫在那裡，這個檔案不重寫。改某個 App 前讀 `docs/apps/<app>.md`。

使用者寫繁體中文，回覆也用繁體中文（台灣用語、全形標點）。

## 只給 Antigravity／Gemini 的補充

- **Skills**：Antigravity 原生讀 `.agents/skills/`。什麼時候讀哪個 Skill、衝突時誰優先，照 `AGENTS.md` 的「Agent Skills」。
- **AI Hub**：有 `AI_Hub_V2` 的工具就照 `AGENTS.md` 的「AI Hub 協作」認領任務、更新 checkpoint、交接；沒有就照同一節的「連不上時」在回覆最後列出未同步的內容。
- 終端機指令只在這個 repo 裡跑；不要改 Git 設定、遠端或 GitHub 帳號。
