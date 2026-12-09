# Folio（原生 Notion 閱讀器）

依《原生 Notion 客戶端 App 開發規劃書 V1.2（整合版）》開發的原生 iOS App。Notion 仍是資料來源；App 提供原生閱讀、本機快取與裝置端 Apple Intelligence。名稱「Folio」是暫定的工作名稱（規劃書寫「尚未命名」），之後改名只要動顯示名稱。

- iOS 27、Swift 5 語言模式、SwiftUI、SwiftData；Bundle ID `com.eason3436.folio`；只有 App 本體，沒有 extension
- CI：`.github/workflows/folio.yml`，發佈到 `folio-latest`
- 資料庫 `Application Support/Folio.store`（不用 default.store）；全文索引 `Application Support/Folio-search.sqlite`；圖片快取 `Caches/FolioImages/`

## 目前進度：Phase 1 完成、Phase 2 完成（0.2.0，待實機驗收）

### Phase 1（原生介面、唯讀、AI 基礎）

| 規劃書項目 | 狀態 | 檔案 |
|---|---|---|
| 四個分頁、各自保留導覽堆疊 | 完成 | `App/RootView.swift`、`App/Navigation.swift` |
| Design System（間距、字級、動畫、觸覺回饋開關） | 完成 | `DesignSystem/` |
| 首頁（日期、問候、搜尋入口、收藏、最近編輯／瀏覽、同步狀態） | 完成 | `Features/Home/HomeView.swift` |
| 工作區階層（展開收合、收藏、長按選單） | 完成 | `Features/Workspace/WorkspaceView.swift` |
| 資料庫清單檢視（狀態、日期、選項、核取方塊；排序） | 完成（唯讀） | `Features/Workspace/DatabaseView.swift` |
| Notion 授權（Internal Integration Token → 鑰匙圈） | 完成 | `Notion/NotionClient.swift`、`Features/Settings/SettingsView.swift` |
| API：`Notion-Version: 2026-12-01`、限流與 Retry-After、只對 GET 重試 | 完成 | `Notion/NotionClient.swift` |
| 本機快取、增量同步、完整掃描處理刪除／撤銷授權 | 完成 | `Sync/SyncEngine.swift` |
| 區塊閱讀器（未知區塊原樣保留） | 完成 | `Features/Reader/`、`Content/NoteBlock.swift` |
| IntelligenceService、模型可用性、SummaryService、AI 快取 | 完成 | `Intelligence/` |
| Safari 式摘要 UI（收合、展開、串流、取消、快取、過期、失敗、不可用） | 完成 | `Features/Summary/IntelligenceSummaryView.swift` |
| Core Spotlight 索引＋ FTS5 備援、語意搜尋（CSUserQuery） | 完成 | `Search/` |
| 示範資料（未連接時試用介面） | 完成 | `Sync/SampleWorkspace.swift` |

### Phase 2（編輯、離線寫入、待辦擷取、UI 一致）

| 規劃書項目 | 狀態 | 檔案 |
|---|---|---|
| Notion 寫入 API（改區塊、插入、刪除到垃圾桶、復原、改屬性、建頁面） | 完成 | `Notion/NotionClient.swift` |
| 持久化離線寫入佇列（依序送出、暫時 ID、合併連續修改） | 完成 | `Sync/Outbox.swift`、`Models/PendingOperation.swift` |
| 衝突處理（保留我的／改用 Notion／兩個都留）、錯誤恢復、待處理清單 | 完成 | `Features/Sync/PendingChangesView.swift` |
| Block Editor（文字類區塊、Enter／刪除合併、轉換類型、刪除可復原、自動儲存） | 完成 | `Features/Editor/`、`Content/BlockWrite.swift`、`Content/RichTextEditing.swift` |
| 未知區塊保護（編輯時鎖住、原樣保留） | 完成 | `Features/Editor/EditorStore.swift` |
| 資料庫：新增項目、編輯屬性、勾核取方塊 | 完成 | `Features/Workspace/PropertyEditor.swift`、`Content/PropertyCodec.swift` |
| 摘要卡片（所有狀態） | 完成 | `Features/Summary/IntelligenceSummaryView.swift` |
| 自然語言搜尋（時間、未完成待辦） | 完成 | `Search/QueryInterpreter.swift`、`Features/Search/SearchView.swift` |
| 待辦擷取（原文驗證、期限解析、去重、確認後寫回） | 完成 | `Intelligence/TaskExtractor.swift`、`Intelligence/DueDateParser.swift`、`Features/Tasks/TaskReviewSheet.swift` |
| 首頁卡片（需要確認的修改、今日待辦、收藏、最近）、快速新增筆記、同步狀態 | 完成 | `Features/Home/`、`Features/Shared/PageComponents.swift` |

Phase 3：分類標籤、跨筆記問答、每日智慧摘要、App Intents、Face ID。摘要存回 Notion 還沒做（規劃書預設不寫回）。

## 設計決定

- **原始 JSON 原樣保存**：每個區塊存 Notion 回傳的完整 JSON（`BlockRecord.raw`），畫面只是讀它；看不懂的區塊顯示「暫不支援」並提供在 Notion 開啟，不轉換、不刪除。之後寫入只做局部修改
- **同步**：回到前景、下拉、打開頁面時同步；一天一次完整掃描（沒再出現的頁面連同索引、AI 快取一起移除），其他時候依 `last_edited_time` 只取變更。頁面內容在打開時檢查版本；`last_edited_time` 只到分鐘，所以剛抓完 2 分鐘內一律重抓
- **2026-12-01 版 API**：搜尋與資料來源查詢只回標題屬性，資料庫畫面先讀結構再用 `filter_properties` 要狀態／日期等屬性；搜尋結果不會把已有的屬性洗掉
- **摘要**：`SummaryService` 管理生成工作（同一頁同一形式只會有一個），畫面只讀狀態。長篇筆記先逐段整理重點再合併，最後一步才串流；串流約每 80 毫秒更新一次畫面。快取記錄內容雜湊與提示詞版本，筆記改了就標示「可更新」，不拿舊摘要冒充新版本。預設不寫回 Notion
- **搜尋**：FTS5 trigram 斷詞，中文三個字以上用索引、兩個字以下 LIKE 掃描；系統語意搜尋（CSUserQuery）有結果就合併，沒有就只用全文索引。「在系統搜尋顯示」關掉時從 Spotlight 刪掉整個網域。示範資料不放進 Spotlight
- **寫入（Phase 2）**：一律先改本機、排進 `PendingOperation`（存在 SwiftData，關掉 App 也不會丟），再依序送出。只送有改的欄位：區塊只送 `rich_text`／`checked`，屬性只送改過的那幾個。送出前先讀 Notion 目前的版本，跟修改前的指紋（類型＋文字＋勾選）不一樣就是衝突，停下來讓使用者決定。寫入遇到 5xx 或斷線不自動重送（可能已經寫進去），標成「不確定」，下次先檢查有沒有寫成功再決定。409 可以重試。新建的區塊／頁面先用 `local-` 開頭的暫時 ID，送出後換成真的 ID（區塊、頁面、後面排隊的操作一起換）
- **rich text 編輯**：只換掉真的改過的那一段，前後的粗體、顏色、連結、提及都保留；新打的字沿用前一個字的格式但不沿用連結。被切開的提及變成文字（保留連結）。每段文字切成 1800 字以內（Notion 上限 2000）
- **編輯器**：每個區塊一個 UITextView（SwiftUI 的 TextField 攔不到「在開頭按刪除」）。表格、同步區塊、圖片這類 App 不會編輯的區塊在編輯模式顯示成鎖住的原樣，前後可以插入新區塊，但不會被改到。刪除是送到 Notion 的垃圾桶，5 秒內可以在 App 復原
- **待辦擷取**：模型只負責找出句子；原句一定要在筆記裡找得到（找不到就是模型編的，丟掉），期限用規則從原句算（以筆記建立日為基準），不用模型猜的日期。重複的、已經勾掉的不列。全部列出來給使用者改、勾選，確認後才寫
- **自然語言搜尋**：用規則拆「時間＋未完成待辦＋關鍵字」，不用模型（每打一個字都要算）；語意搜尋仍用整句。畫面顯示「理解為…」，可以改回只用關鍵字
- **今日待辦**：資料庫裡日期到今天（含逾期）、狀態不是「完成／Done」、唯一的核取方塊沒勾的項目，加上最近一週筆記裡沒勾的待辦方塊。完全從本機快取算
- **隱私**：Token 只在鑰匙圈；紀錄不寫 Token、筆記內容、提示詞與生成結果。頁面可「排除在 AI 與搜尋之外」

## 已知限制

- 不能移動區塊（拖拉排序）、不能縮排／取消縮排；「轉換成」其他類型是刪掉舊的、建一個新的（Notion API 不能改區塊類型），所以區塊 ID 會變
- 屬性是「最後寫入的為準」（Notion 沒有屬性的版本號），只有區塊文字有衝突偵測
- 標題、文字、待辦可以改；表格、資料庫內嵌、程式碼、方程式區塊不能在 App 裡改
- 摘要不能存回 Notion
- 今日待辦的「完成」只認名稱是「完成／已完成／Done／Complete…」的狀態選項
- 背景同步（BackgroundTasks）還沒做，只在前景同步
- 在 LiveContainer 裡執行時，Spotlight 索引屬於 LiveContainer，點系統搜尋結果會打開 LiveContainer 而不是這個 App；App 內搜尋不受影響
- `last_edited_time` 精度只到分鐘、Notion 沒有逐區塊的變更通知，所以增量同步以頁面為單位
- 語意搜尋與摘要在繁體中文的實際品質、上下文大小、耗電都還沒實機驗證；`ContextManager.chunkBudget` 是保守估計

## 驗收步驟（實機）

1. 未連接：首頁看到示範資料；打開「辯論課筆記」→ 點「摘要」→ 看到生成中的流動線條 → 串流 → 完成，有拷貝／重新生成／更多（換形式）
2. 收合再展開：直接顯示，不重新生成；生成中收合，列上顯示「生成中」
3. 搜尋「胺基酸」「反駁」（兩個字）都找得到；結果有摘錄、位置、時間，下面寫搜尋範圍
4. 設定 › Notion 貼上 Token（整合要有讀取內容權限、頁面要分享給整合）→ 示範資料消失、開始同步
5. 工作區看到實際階層；打開頁面 → 第一次會下載，之後秒開；飛航模式下仍可讀、圖片仍在
6. 在 Notion 改一頁 → 回 App 下拉 → 內容更新，摘要顯示「可更新」
7. 在 Notion 取消分享一頁 → 設定 › 完整重新同步 → 那頁從工作區、搜尋消失
8. 深色模式、最大字級、VoiceOver、減少動態效果（摘要圖示與線條不再流動）

Phase 2（整合要加「更新內容」「插入內容」權限，用測試頁面，不要用重要筆記）：

9. 打開測試頁 → 鉛筆 → 改一段文字、Enter 新增一行、在開頭刪除合併、轉成待辦 → 完成 → 在 Notion 看到一樣的內容，原本的粗體、連結還在
10. 頁面有表格或同步區塊：編輯時顯示鎖住，改完後 Notion 上那個區塊沒變
11. 刪除一行 → 5 秒內按復原 → 回來；不按的話在 Notion 垃圾桶找得到
12. 飛航模式下改幾段 → 頁首顯示「離線中，N 項修改會在連線後送出」→ 關飛航 → 自動送出
13. 在 App 改一段（先別連線），同時在 Notion 改同一段 → 連線 → 出現「需要你確認」→ 三種選項都試一次
14. 資料庫 ＋ 新增項目、改狀態／日期、勾核取方塊；首頁今日待辦出現到期的項目，勾掉會從清單收掉
15. 頁面 ⋯ › 擷取待辦事項：每項都有原句，期限合理（「下週五」→ 正確日期，只寫「週三」標「推測」），確認後加到這頁或待辦資料庫
16. 搜尋「上週的筆記」「最近未完成待辦」：顯示「理解為…」，結果符合時間；按「只用關鍵字」改回一般搜尋
17. 首頁右上角新增筆記 → 第一次選位置 → 直接進入編輯 → 在 Notion 出現新頁面
