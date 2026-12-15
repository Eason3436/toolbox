# 工作區 2.0：後端與 MCP 需求（給有後端權限的 AI）

App 0.6.0 已經做完不需要新 API 的部分（見 `README.md`「工作區 2.0」）。下面這些要在 AI Hub 後端（`ai-hub-ios` Edge Function 與 MCP 伺服器 `AI_Hub_V2`）加上，App 才能做。**這個 repo 的環境沒有後端權限，所以只寫規格、不部署。**

## 不能動的

- 不重建資料庫、不改 Recap、不改 Auth provider、管理白名單、排程、各 Agent 的 MCP 權限
- 不擴大共用帳號（Claude）對私人工作區、私人記憶的存取
- 測試工作區 `2b475e8c-637c-48d1-9e4f-3f575c50e579`（Dot → Claude → Muse 三版）的歷史不能改，只能讀
- 不自動同步聊天；checkpoint 只存 draft、requirements、sources、summary、next_steps，不存憑證、無關對話或敏感資料

## 原生 API（`ai-hub-ios` 新 action）

全部用使用者自己的 access token，照現有 action 的驗證方式。寫入都要 `expected_revision`（或 `expected_updated_at`）＋`request_key`（同一次重試沿用、伺服器去重），409 回最新版本號、不覆蓋。

| action | args | 回傳 | 備註 |
|---|---|---|---|
| `workspace_create` | `title`、`visibility`（private／personal／shared，預設 private）、`sync_mode`（預設 manual）、`task_id?`、`request_key` | 新的 workspace | 建立者＝登入的使用者 |
| `workspace_rename` | `workspace_id`、`title`、`expected_revision`、`request_key` | workspace | 只改標題，不建新版本 |
| `workspace_archive`／`workspace_unarchive` | `workspace_id`、`expected_revision`、`request_key` | workspace（含 `archived_at`） | 不刪除；overview 預設不列封存的，加 `include_archived` 參數 |
| `workspace_set_sync` | `workspace_id`、`sync_mode`（manual／milestone）、`expected_revision`、`request_key` | workspace | **milestone 只能由使用者本人在 App 或明確同意後開**；預設 manual |
| `workspace_restore` | `workspace_id`、`revision`（要還原的舊版）、`expected_revision`（目前最新）、`request_key` | 新的 version | 還原＝把舊版內容存成**新 revision**，`parent_revision` 指向目前最新，記錄 `restored_from`，作者是使用者 |
| `workspace_link_task`／`workspace_unlink_task` | `workspace_id`、`task_id`、`request_key` | 兩邊的關聯 | 任務⇄工作區雙向；只有兩邊都看得到的人能連。共用任務的 checkpoint 只能放所有接收者都能讀的 `workspace_id` |
| `workspace`（擴充） | 加回傳 `archived_at`、`linked_task_ids`、每個 version 的 `restored_from` | | App 會寬鬆解碼，沒給就不顯示 |

## MCP（`AI_Hub_V2`）

- 已有：`find_workspace`、`resume_workspace`、`save_checkpoint`、`list_workspace_versions`、`restore_workspace`、`create_workspace`、`set_workspace_sync`、`get_continuity_policy`
- 要補：`rename_workspace`、`archive_workspace`／`unarchive_workspace`、`link_workspace_task`／`unlink_workspace_task`
- 工具說明要寫清楚的續作流程（App 的「複製續作指令」也是這個順序）：
  1. 收到續作意圖先 `find_workspace`；多個候選先問使用者，不重複建立
  2. `resume_workspace` 讀最新完整版本（draft、requirements、sources、summary、next_steps）
  3. 保存前 `get_continuity_policy`：manual 要使用者明確同意；milestone 只在授權的階段成果後提出，客戶端仍要核准
  4. `save_checkpoint` 帶 `expected_revision`（讀到的最新版）與新的 `request_key`；衝突時重讀、合併或詢問，不覆蓋
  5. 還原用 `restore_workspace`，存成新版本

## 驗收（後端部署後，在 iPhone 17 Pro Max 上）

- 三個 AI 輪流接續同一個**新的**測試工作區（不用 2b475e8c 那個），版本鏈正確、作者是各自的品牌
- 兩個 AI 用同一個 `expected_revision` 同時保存：一個成功、一個 409
- 同一個 `request_key` 重送：只產生一個版本
- 模式切換：manual ⇄ milestone，沒有使用者同意時不能切到 milestone
- 無權限：其他人的私人工作區 → 403，App 顯示「沒有權限」不當成空資料
- 還原：舊版還原成新版本，歷史與作者都保留
