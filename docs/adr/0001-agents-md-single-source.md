# 0001. `AGENTS.md` 是所有 AI 共用規範的唯一來源

- 狀態：已採用
- 日期：2026-12-17
- 範圍：`AGENTS.md`、`CLAUDE.md`、`GEMINI.md`、`docs/`

## 背景

這個 repo 同時由 Claude Code、Codex、Antigravity 等 AI 開發。原本所有說明都在 65 KB 的 `CLAUDE.md`，`AGENTS.md`、`GEMINI.md` 再各寫一份精簡版 Skill 規則，改規則時三份要一起改，容易不一致。

- Codex 原生讀 `AGENTS.md`，預設只讀前 32 KiB（`project_doc_max_bytes`），65 KB 的 `CLAUDE.md` 對它太大。
- Antigravity 原生載入根目錄的 `AGENTS.md` 和 `GEMINI.md`（不展開 `@AGENTS.md`），每個檔案超過 24,000 bytes 就按行截斷（2026-12-18 PR #40 的獨立審查依 Antigravity 的規則文件指出；這是目前已知最嚴的上限）。
- Claude Code 讀 `CLAUDE.md`，支援用 `@檔名` 引入其他檔案；Gemini CLI 的 `GEMINI.md` 也支援，Antigravity 不支援。
- `CLAUDE.md` 每次都整份載入，但大部分是各 App 的細節，跟這次的工作多半無關。
- repo 是公開的，原本 `CLAUDE.md` 有身分、帳號歸屬等背景；2026-12-14 已決定這些只放 AI Hub 記憶 `project.toolbox_repo`。

## 決定

- **`AGENTS.md` 是唯一的共用規範**：開發流程、先搜尋現有實作、修改原則、品質檢查、Agent Skills、建置與發佈、限制、公開 repo 與權限、AI Hub 協作、持續維護。保持在 22,000 bytes 以下：`quality.py check` 的 DOC902 對 `AGENTS.md`、`CLAUDE.md`、`GEMINI.md` 超過 24,000 bytes（最嚴的 Antigravity 上限）報錯誤，超過 22,000 bytes 報警告，留一點空間給下一次修改。
- `CLAUDE.md`、`GEMINI.md` 第一行 `@AGENTS.md` 引入，另外只寫該工具自己的補充；也寫一句「沒看到就先讀 `AGENTS.md`」，給不支援引入的工具（`GEMINI.md` 另外說明 Antigravity 的載入方式）。
- 各 App 的細節原文搬到 `docs/apps/<app>.md`，改那個 App 前才讀。跨 App 的內容拆成 `docs/architecture.md`、`docs/design-system.md`、`docs/api-contracts.md`、`docs/adr/`、`docs/quality/`。
- 身分、帳號、設計畫布連結不寫在 repo，`AGENTS.md` 指向 AI Hub 記憶 `project.toolbox_repo`、`project.toolbox_repo.workflow`。

## 考慮過的其他做法

- **維持 `CLAUDE.md` 為主、其他檔案指過去**：Codex 讀不完，三份重複的 Skill 規則還在。
- **三份各自完整**：最容易不一致。
- **用符號連結讓三個檔名指向同一份**：Windows 預設不支援符號連結，各工具的補充也沒地方寫。

## 影響

- 改規則只改 `AGENTS.md`；新增 Skill 只改它的表格。
- App 的現況寫在 `docs/apps/`，`AGENTS.md` 不再隨每次 App 更新變長。
- 沒有 AI Hub 工具的 AI 讀不到身分規則；`AGENTS.md` 只寫了「公開 repo 不能放什麼」和「連不上時怎麼做」，足夠安全地工作。

## 修訂

- 2026-12-18：DOC902 的上限從 32 KiB（Codex）改為 24,000 bytes（Antigravity），並加上 22,000 bytes 的警告線；`AGENTS.md` 從 24,029 bytes 精簡到 22,000 bytes 以下（App 一覽只寫 release tag 與檔名，下載網址的格式只在「給使用者 IPA 的規則」寫一次），沒有刪掉任何規則。
