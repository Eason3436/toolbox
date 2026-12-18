# CLAUDE.md

@AGENTS.md

上面那行會把 `AGENTS.md` 整份載入。如果沒看到它的內容，**先讀根目錄的 `AGENTS.md`**：所有 AI 共用的規範（開發流程、搜尋現有實作、品質檢查、Agent Skills、建置與發佈、限制、AI Hub 協作）只寫在那裡，這個檔案不重寫。改某個 App 前讀 `docs/apps/<app>.md`。

使用者寫繁體中文，回覆也用繁體中文（台灣用語、全形標點）。

## 只給 Claude Code 的補充

- **Skills**：`.claude/skills/<名稱>` 是指向 `.agents/skills/<名稱>` 的符號連結，本機、雲端都會自動載入。自動載入沒出現時，直接讀 `.agents/skills/<名稱>/SKILL.md`（`apple-design`、`swiftui-pro`、`de-ai-ui`，什麼時候讀見 `AGENTS.md`）。
- **AI Hub**：MCP 伺服器 `AI_Hub_V2`。工具還在連線時用 ToolSearch 搜 `AI_Hub` 等它。記憶、工作區、學習狀態等應用層操作的規則在 AI Hub 記憶 `project.toolbox_repo.workflow`，身分與帳號規則在 `project.toolbox_repo`，開工前都要讀。
- **雲端工作階段**：容器是暫時的，可恢復的進度寫進 AI Hub 任務 checkpoint，不要只留在容器裡。沙盒沒有 Xcode；純 Swift 套件可以裝 Linux 版 Swift 到 `/opt/swift` 跑 `swift test`，品質工具的安裝方法見 `docs/quality/README.md`。
- **PR**：使用者要求才開。照 `.github/pull_request_template.md` 填，內文同樣不能有個人資料或後端網址。
