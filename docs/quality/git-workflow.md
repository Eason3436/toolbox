# Git 分支與 PR 開發流程

本文件補充根目錄的 AGENTS.md，適用所有開發者和 AI（Antigravity、Claude Code、Codex 等）。

## 1. 開發前

- 先認領 AI Hub 任務，查現有分支／PR／checkpoint，避免同題另開。接續既有任務時使用其已確認的分支；新任務才從最新的 `origin/main` 建獨立分支。
- 一個任務一個分支；命名可用 `feat/<主題>`、`fix/<主題>`、`docs/<主題>`。保留工具自動建立的獨立分支亦可。
- 禁止直接提交或 push 至 `main`，禁止 force push、繞過分支保護或覆蓋他人修改。若本機已有未提交變更，先確認歸屬，不自行清除或混入。
- **發佈只在 `main`**（`docs/adr/0012-release-only-from-main.md`）：分支 push 只產生 Actions artifact。從 2026-12-25 以前的 `main` 分出的舊分支還帶著舊 workflow，push 仍會更新正式 Release：先合併最新的 `main` 再 push。不得自行改正式部署流程。

## 2. PR 與開發

- 使用者授權開發任務即按本流程自動建立 PR，不需每次另外詢問；若使用者明確要求只做本機或唯讀檢查則例外。
- 大型改動、跨 App、多階段或跨 AI 接續任務：安全推送第一批提交後先開 Draft PR，後續 push 到同一分支、更新同一 PR／AI Hub checkpoint，不另開重複 PR。
- 小型且完成的改動：可直接建立 PR。仍在開發、測試或有阻礙時用 Draft PR。
- PR 的 base 一律為 `main`，依 `.github/pull_request_template.md` 填寫實際變更、搜尋、測試、限制與未驗證事項。公開 repo 不放個人資料、秘密或私人測試資料。
- 每次 push 前執行適用的本機檢查（見 `docs/quality/README.md`），有缺失工具或環境限制須說明。

## 3. 審查與合併

- 開發完成、必要測試已有結果且可供審查後，把 Draft PR 標成 Ready for review。CI 尚未完成時仍不得合併。
- 確認最新 PR head 的 Quality 檢查、所有適用 App 的編譯及測試均成功，不能把跳過、取消、未執行或容許失敗當作通過。先解決衝突、必要的審查意見與未完成的驗收，再以最新提交重跑檢查。無法執行的檢查須列為阻礙。
- 高風險及跨 App 變更安排獨立審查；一般小改動也要檢視 diff。審查依 `docs/quality/review-checklist.md`。AI 不得以自己的審查取代所需的獨立核准。
- 全部符合後才可請使用者或具授權的維護者合併。只有使用者明確授權 AI 合併該 PR，且上述條件及 GitHub 保護規則均滿足時，AI 才代為合併；不得自行合併尚未確認的改動。
- 確認 PR 已合併且不再有其他工作依賴分支後，由授權人員或 repo 自動清除已合併分支；不刪除他人的未合併分支。更新 AI Hub 任務、記錄合併 commit 及可用 Release。PR 建立、合併、發佈、驗收完成應分開記錄。

## 4. GitHub 強制保護（維護者設定）

由有管理權限的維護者在 Settings > Rules > Rulesets 或 Settings > Branches 中為 `main` 設定：要求 PR、必要 Quality 狀態檢查（工作名稱「檢查新增的程式」，以實際 GitHub 顯示為準）、至少一位非作者的審查者、禁止 force push 和刪除 main；不設定日常繞過。其他 App workflow 有路徑條件，應先確認所有 PR 都能得到相應狀態，再將其設為必要檢查，以免無關文件 PR 卡住。設定後確認直接 push 被拒且正常 PR 可合併。不因文件規範存在就假設 GitHub 保護已啟用。

這項設定不在一般 AI 的 repo 修改授權內；由擁有者操作，不變更協作者權限、Secrets 或正式部署。
