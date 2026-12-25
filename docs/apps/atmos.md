# Atmos 台灣天氣（`Atmos/`）

> 改這個 App 前先讀這份；共用規則（工作流程、品質檢查、限制）在根目錄 `AGENTS.md`。
> 內容是 2026-12-17 從 `CLAUDE.md` 原文搬來的，之後這個 App 的現況只更新這裡。

- 原始碼：`Atmos/`
- Workflow：`.github/workflows/atmos.yml`
- 更新日誌：`Atmos/Atmos/Features/Settings/ChangelogView.swift`（每次更新加一筆，同步改 `project.yml` 的 `MARKETING_VERSION`）

## 現況與決定

依使用者的「Atmos — 台灣個人天氣 App 開發規劃書 v1.0」（2026-12-10）做的個人天氣 App。階段 0（可行性）報告在 `Atmos/docs/PHASE0.md`，資料集 manifest 在 `Atmos/docs/datasets.json`。
- 使用者的決定（2026-12-10）：**路線 B**（免費側載、不架後端、沒有 APNs；打開 App 時判斷、自動開即時動態倒數）；CWA 授權碼、環境部 API Key 使用者自己申請，在 App「設定 › 資料來源」輸入、存鑰匙圈，**不進 repo／IPA**；**裝在 LiveContainer 裡**；名稱 Atmos、**Bundle ID `com.void.atmos`**（使用者指定，不是 com.eason3436 前綴）
- 資料：CWA 公開 S3（`cwaopendata.s3.ap-northeast-1.amazonaws.com`，不用金鑰、支援 Range），失敗時有授權碼就走 fileapi；格點（雷達 O-A0059-001、1 小時 QPF F-B0046-001）只用 HTTP Range 抓附近幾列（`If-Match` ETag 防止讀到一半換檔）；整檔資料（測站、鄉鎮預報、警特報、AQI）存 Application Support/Atmos/Feeds，條件式下載（304）、離線顯示舊資料（`Services/Feed.swift`）
- 一小時降雨：雷達合成回波現在＋30 分鐘前（`history/Observation/<台灣時間>compref_mosaic.xml`）→ 移動向量 → 外延 60 分鐘 → Z-R 換雨強 → `RainEngine` 狀態機（遲滯記憶存 UserDefaults，同一張雷達圖重算不累加）。只有 QPF 時只顯示 1 小時累積量，不假裝逐分鐘。雨強分級是 App 自訂，畫面要標明
- `Packages/AtmosCore`：純 Swift，Linux 可跑 `swift test`（沙盒有 /opt/swift），CI 在 ubuntu 也跑；格點 TWD67 換算、解析、外延、狀態機、368 鄉鎮（`Resources/towns.json`）、日出日落、`RainSummary`（畫面和即時動態共用的文字）都在這裡，要改邏輯先改這裡加測試
- 即時動態用 LC 的 `LCLiveActivityAttributes`（`bars`／`barsStart`／`barStep` 畫接下來每 10 分鐘的雨，2026-12-10 為 Atmos 加的欄位，LiveContainer 的 widget 一起改）；小工具用 `LCWidgetSnapshot`（`Services/WidgetPublisher.swift`）
- iOS 26 起、Swift 5 語言模式（AtmosCore 是 Swift 6 套件）；地點清單存 `Application Support/Atmos/places.json`，沒用 SwiftData
- 更新日誌：`Atmos/Atmos/Features/Settings/ChangelogView.swift`，每次更新加一筆並同步改 `Atmos/project.yml` 的 `MARKETING_VERSION`
- 使用者手機上的是 2.0.0（從分支 `claude/optimistic-hypatia-ary67f` 發佈），`main` 還是 0.1.0；合併前 `atmos.yml` 不會自動發佈 `main` 的版本（TD-22）
