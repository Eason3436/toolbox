# 記憶庫分類與各 Agent 存取權限：後端規格

App 0.7.0 的介面已經做好，**正式後端還沒有部署**。這份給有正式後端權限的人或 AI 用；決定與原因在 `docs/adr/0010-memory-library-acl.md`。

> 寫這份時讀不到正式資料庫的 schema 和函式原始碼。SQL 在本機 PostgreSQL 16 用虛構資料測過，但 `02_adapters.sql` 的表名、欄位名是**假設**，部署前一定要逐一核對。
>
> **2026-12-22 核對結果：`02_adapters.sql` 跟正式 schema 不符，不能照原樣套用。** 擁有者表、Agent 的欄位（擁有者、是否可管理、期限、`capabilities` 型別）與既有授權函式的參數都不同，要由看得到正式 schema 的人改寫並重跑測試。詳情在 AI Hub 的後端部署任務。

## 檔案（`AIHub/backend/memory-libraries/`）

| 檔案 | 內容 |
|---|---|
| `01_schema.sql` | 記憶庫、分類對照、權限矩陣、設定、只能新增的稽核表（全部是新表） |
| `02_adapters.sql` | 唯一碰到既有 schema 的地方：記憶與擁有者、管理者判斷、Agent 的其他授權上限、舊授權判斷 |
| `03_functions.sql` | 集中授權函式、管理入口、權限收回與授予 |
| `rollback.sql` | 移除全部新物件 |
| `tests/test_memory_libraries.py` | 在暫時的本機 PostgreSQL 跑：`python3 AIHub/backend/memory-libraries/tests/test_memory_libraries.py` |

## 規則

- 一筆記憶只屬於一個記憶庫，記在獨立的對照表；沒有列就是「未分類」。記憶原文、ID、版本、關聯、visibility 都不改。
- 權限主鍵是 擁有者 × Agent × 記憶庫，值是 `deny`／`read`／`write`，沒有列就是 `deny`。新 Agent、新記憶庫因此預設拒絕。
- 有效權限＝OAuth scope ∩ profile ∩ 身分 ∩ visibility ∩ 核准要求 ∩ 記憶庫權限。**新函式回傳允許之後，原本的檢查仍要全部通過。**
- `write` 只含讀取、新增、修改、封存與還原；不含永久刪除、改分享範圍、移動分類、管理權限。
- 沒有讀取權限時回「memory not found」，跟 ID 不存在一樣，不洩漏標題、筆數或是否存在。
- 沒有擁有者的記憶：全部 `off` 時維持原行為；要啟用時只要還有任何一筆就回 409（`memory_access` 的 `unowned_count` 是筆數，App 會停用啟用按鈕並說明）；啟用後才出現的一律拒絕。歸屬要由使用者確認，不自動指定。
- `mode = 'off'`（部署後的預設）：不限制，行為跟以前一樣。使用者在 App 檢查並啟用後變成 `enforce`。App 沒有關閉的功能。

## 整合到既有路徑

每個 Agent 路徑都要加，少一個就是旁漏。`tests/agent_paths_stub.sql` 有每一種的寫法。

| 路徑 | 加什麼 |
|---|---|
| 列表、搜尋、語意搜尋、索引、統計、匯出 | `where ai_hub.memory_acl_allows(agent, memory_id, 'read')`，要在計算總筆數與 `limit` **之前** |
| 讀單筆、版本列表、讀某一版 | 開頭呼叫 `ai_hub.assert_memory_access(agent, memory_id, 'read')` |
| 關聯與圖譜 | 連線**兩端**都要 `read`；建立或移除關聯：來源要 `write`、目標要 `read` |
| 修改、改名、標籤、封存、解除封存、還原 | 寫入的同一個交易裡先呼叫 `assert_memory_access(agent, memory_id, 'write')` |
| 新增 | `library := assert_memory_create(owner, agent, library_id)`，寫入後 `memory_library_register(id, library)`，同一個交易 |
| 其他會帶出記憶內容的功能（工作區、交接、課堂資料、快取的摘要） | 凡是由記憶產生的內容，都要依原記憶檢查 `read` |

- `agent` 只能來自驗證過的憑證綁定，不能取自請求參數。
- MCP Bearer、MCP OAuth、REST v1、舊 MCP 工具都要經過同一組函式。不要在各個 Edge Function 裡各寫一份判斷。
- 不能在 Edge Function 或 session 快取權限結果，撤銷後的下一個請求才會立即被擋。
- 向量或全文索引查完後要用 `memory_acl_allows` 過濾；索引本身不能讓 `anon`／`authenticated` 直接讀。
- MCP 的 `save_memory` 加選用參數 `library_id`。啟用後沒帶就視為「未分類」，該 Agent 在「未分類」沒有讀寫權限時會被拒絕。舊 client 不用重新連線。

## `ai-hub-ios` 新增的 action

都要使用者的 access token，驗證後把使用者 ID 傳給 `public.ai_hub_memory_admin(user_id, action, args)`（只有 `service_role` 能執行）。**Agent 的 token 一律 403**，也不要做成 MCP 工具。

| action | args | 回應 |
|---|---|---|
| `memory_access` | 無 | `mode`、`acl_revision`、`unowned_count`、`libraries[]`、`agents[]`、`audit[]`（最近 100 筆） |
| `memory_library_create` | `request_key`、`name` | `id`、`revision` |
| `memory_library_rename` | `library_id`、`name`、`expected_revision` | `id`、`revision` |
| `memory_move` | `library_id`、`expected_acl_revision`、`items[]`：`memory_id`＋`expected_library_id`（1–100 筆，全部成功或全部失敗） | `ok` |
| `memory_access_update` | `expected_acl_revision`、`changes[]`：`agent_id`＋`library_id`＋`access`（1–200 項） | `revision` |
| `memory_access_activate` | `expected_acl_revision` | `ok` |

- `agents[]`：`agent_id`、`manageable`、`ceiling`（其他授權最多允許到哪裡）、`limits`（`disabled`／`expired`／`profile`／`oauth_scope`／`identity`）、`grants`（記憶庫 ID → 權限）、`impact`（未啟用時的試算筆數）。
- SQLSTATE 對應 HTTP：`AH400` → 400、`AH403` → 403、`AH409` → 409。其他錯誤回 500，不要把資料庫訊息傳出去。
- 既有 action 只加欄位：`memories`、`memory` 的記憶加 `library_id`；`memories`、`memory_graph` 加選用篩選 `library_id`（總筆數也要照篩選算）；`memory_create` 加選用 `library_id`（不存在或不屬於使用者回 400），寫入後呼叫 `memory_library_register`。
- 不認得的 action 維持回 400：App 靠它判斷「伺服器尚未支援」。

## 部署順序

1. **備份**資料庫，匯出目前的 RPC、Edge Function 原始碼與 Agent 授權。
2. 核對 `02_adapters.sql`：記憶表與擁有者欄位、`memory_admin_is_owner`（跟現有管理 action 同一個判斷）、`memory_acl_agents`（`manageable` 照現有白名單；上限要包含 OAuth scope）、`memory_legacy_allows`（呼叫現有的判斷函式）。`owner_id` 要跟登入使用者的 ID 是同一個值，不同的話在這裡對應。
3. **乾跑**：在從備份還原的測試資料庫或 branch 套用 `01` → `02` → `03`，比對記憶、版本、關聯的筆數與雜湊前後相同，再用虛構資料跑整份測試。
4. 正式套用三個 SQL。這時 `mode` 是 `off`，沒有行為改變。
5. 整合上表的所有 Agent 路徑並部署，再部署 `ai-hub-ios`。用 `off` 模式確認所有既有連線照常。
6. 用虛構記憶與至少兩個真實 Agent 連線測試後刪除虛構資料（測試要用獨立的擁有者，不要動使用者的 `mode`）。
7. 交給使用者：在 App 分類記憶、設定權限、看「檢查並啟用」的影響後自己啟用。**部署的人不替使用者開放權限或啟用。**

回滾：先還原 RPC 與 Edge Function，再執行 `rollback.sql`。只想暫停就把 `mode` 改回 `off`。兩種都會讓 Agent 回到導入前的存取範圍，要先得到使用者同意。

## 初始權限提案（等使用者確認）

- 所有記憶先留在「未分類」，不自動猜分類，也不自動開放任何權限。
- 每個 Agent 的初始權限都是拒絕。啟用前 App 會列出每個 Agent 會少掉幾筆，由使用者決定要開放哪些。
- 已經有限定例外授權的 Agent：舊判斷仍然有效，開放整個記憶庫不會讓它看到例外以外的 personal／private 記憶；但沒開放那個記憶庫，啟用後例外的那幾筆也會讀不到。啟用前要先把那幾筆移到對的記憶庫並開放唯讀，再確認可讀筆數跟原本一樣。

## 部署後的驗收

- 拒絕：搜尋、直接 ID、版本、圖譜、統計都看不到標題與筆數；唯讀：不能新增、修改、封存、還原；讀寫：只能改指定的記憶庫。
- 跨擁有者、已暫停、已過期的 Agent 被擋。
- 保持 MCP 連線不斷，在 App 撤銷權限，下一個呼叫就被拒絕。
- 用 Agent token 呼叫六個新 action 全部 403；`anon`／`authenticated` 直接呼叫 RPC、讀新表都被拒絕。
- Bearer、OAuth、REST v1 三條路徑結果相同。
