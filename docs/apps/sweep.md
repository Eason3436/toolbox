# Sweep 相簿清理（`Sweep/`）

> 改這個 App 前先讀這份；共用規則（工作流程、品質檢查、限制）在根目錄 `AGENTS.md`。
> 內容是 2026-12-17 從 `CLAUDE.md` 原文搬來的，之後這個 App 的現況只更新這裡。

- 原始碼：`Sweep/`
- Workflow：`.github/workflows/sweep.yml`
- 更新日誌：`Sweep/Sweep/Features/Settings/ChangelogView.swift`（每次更新加一筆，同步改 `project.yml` 的 `MARKETING_VERSION`）

## 現況與決定

依使用者的「照片／影片清理 App 開發規劃書（自用版）」做的相簿清理 App（2026-11-17）。照片頁每次隨機抽一組，先攤成扇子從底部浮上來（`FanView`），點一下用 zoom 轉場（fullScreenCover，不要改回 push：藏分頁列會讓返回時排版跳）進整理畫面（`PhotoDeckView`）：往左下一張、往右上一張、按住往上拖時假動態島變大、放開吸進動態島（`Features/Shared/DynamicIsland.swift`，在動態島位置畫純黑膠囊）、可復原、兩指捏小看前後 3 天（`DayGridView`）；影片頁是直向分頁短影音（最多 3 個 `AVPlayer`）。刪除一律「先標記、再批次刪除」（`Services/DeletionQueue.swift`），系統確認視窗只跳一次。
- 分類：照片／截圖／自拍／原況照片／動圖（自拍、動圖用系統智慧相簿）；統計只分照片、截圖、影片三類
- SwiftData：`ViewedAsset`（`assetID`、`wasDeleted`；`id`／`isDeleted` 會跟 SwiftData 撞名）、`CleanStats`；設定用 `@AppStorage`（`Services/Settings.swift`）
- 照片資訊在卡片背面：點照片或下方膠囊翻面（`PhotoInfoView`，往上拖是刪除，所以不是往上拉；背面一直掛著、資訊在背景先讀、地圖用 MKMapSnapshotter，翻面才不卡）；後面那張平常淡、模糊，拖動時才變清楚；影片照原比例放在狀態列和進度條之間，其餘用同一個 AVPlayer 的第二個 layer 放大＋模糊填滿；照片分頁整個用深色配色（背景是模糊照片壓暗）；地名用 `MKReverseGeocodingRequest`
- iOS 27、Swift 5；`com.eason3436.sweep`；只有 App 本體，沒有 extension
- 更新日誌：`Sweep/Sweep/Features/Settings/ChangelogView.swift`（統計 → 齒輪 → 更新日誌），每次更新加一筆並同步改 `Sweep/project.yml` 的 `MARKETING_VERSION`
- 細節、跟規劃書不同的地方、驗收步驟見 `Sweep/README.md`
