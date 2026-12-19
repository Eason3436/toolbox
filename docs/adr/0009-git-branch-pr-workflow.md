# 0009. 分支開發、Draft PR 與合併門檻

- 狀態：已採用
- 日期：2026-12-19
- 範圍：全 repo、所有開發 AI
- 編號：0008 已用於既有足跡修復分支，本決定使用 0009，避免後續重編號。

## 背景

既有 AGENTS.md 已要求分支與 PR，但沒有明訂 Draft PR、禁止推送 main、合併門檻與接續開發；Claude 補充規範原本另要求使用者指示才開 PR，導致不同 Agent 行為不一致。多個 AI 共用 repo 時也須避免重複分支和未經驗收的發佈。

## 決定

- 共用流程由 AGENTS.md 指向 `docs/quality/git-workflow.md`，Claude、Antigravity 與 Codex 沿用同一規範。PR 模板加入分支及合併檢核。
- 不直接 push main；大型或跨 Agent 任務採 Draft PR，小型完成變更可直接開一般 PR；必要檢查與審查成功後才由授權人員合併。
- GitHub branch protection／ruleset 由管理者另行設定，文件不能取代伺服器強制檢查。
- 保留 ADR 0004 的部署範圍限制：本次不改發佈用 workflow，已知 TD-02 須在推送可能發佈的變更前處理或取得同意。

## 考慮過的其他做法

- 每次由使用者口頭提醒：容易遺漏且不同 AI 的行為不一致。
- 所有 PR 一律為 Draft：小修正增加不必要的轉換步驟。
- 只靠 GitHub 保護：無法指導 AI 何時開 Draft PR、如何交接和記錄測試。

## 影響

合併前有可檢視的 diff、測試和驗收紀錄，降低直接修改 main 的風險。實際強制保護仍需維護者另行啟用與驗證；分支測試發佈隔離仍屬 TD-02。
