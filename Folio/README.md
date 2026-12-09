# Folio（原生 Notion 閱讀器）

依《原生 Notion 客戶端 App 開發規劃書 V1.2（整合版）》開發的原生 iOS App。Notion 仍是資料來源；App 提供原生閱讀、本機快取與裝置端 Apple Intelligence。名稱「Folio」是暫定的工作名稱（規劃書寫「尚未命名」），之後改名只要動顯示名稱。

- iOS 27、Swift 5 語言模式、SwiftUI、SwiftData；Bundle ID `com.eason3436.folio`；只有 App 本體，沒有 extension
- CI：`.github/workflows/folio.yml`，發佈到 `folio-latest`
- 資料庫 `Application Support/Folio.store`（不用 default.store）；全文索引 `Application Support/Folio-search.sqlite`；圖片快取 `Caches/FolioImages/`

## 目前進度：Phase 1（原生介面、唯讀、AI 基礎）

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

Phase 2 起：Block Editor、離線寫入佇列與衝突處理、待辦擷取、摘要存回 Notion。Phase 3：分類標籤、跨筆記問答、每日智慧摘要、App Intents、Face ID。

## 設計決定

- **原始 JSON 原樣保存**：每個區塊存 Notion 回傳的完整 JSON（`BlockRecord.raw`），畫面只是讀它；看不懂的區塊顯示「暫不支援」並提供在 Notion 開啟，不轉換、不刪除。之後寫入只做局部修改
- **同步**：回到前景、下拉、打開頁面時同步；一天一次完整掃描（沒再出現的頁面連同索引、AI 快取一起移除），其他時候依 `last_edited_time` 只取變更。頁面內容在打開時檢查版本；`last_edited_time` 只到分鐘，所以剛抓完 2 分鐘內一律重抓
- **2026-12-01 版 API**：搜尋與資料來源查詢只回標題屬性，資料庫畫面先讀結構再用 `filter_properties` 要狀態／日期等屬性；搜尋結果不會把已有的屬性洗掉
- **摘要**：`SummaryService` 管理生成工作（同一頁同一形式只會有一個），畫面只讀狀態。長篇筆記先逐段整理重點再合併，最後一步才串流；串流約每 80 毫秒更新一次畫面。快取記錄內容雜湊與提示詞版本，筆記改了就標示「可更新」，不拿舊摘要冒充新版本。預設不寫回 Notion
- **搜尋**：FTS5 trigram 斷詞，中文三個字以上用索引、兩個字以下 LIKE 掃描；系統語意搜尋（CSUserQuery）有結果就合併，沒有就只用全文索引。「在系統搜尋顯示」關掉時從 Spotlight 刪掉整個網域。示範資料不放進 Spotlight
- **隱私**：Token 只在鑰匙圈；紀錄不寫 Token、筆記內容、提示詞與生成結果。頁面可「排除在 AI 與搜尋之外」

## 已知限制

- 第一版唯讀：不能編輯、不能勾待辦、摘要不能存回 Notion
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
