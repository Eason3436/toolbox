# 架構

整個 repo 的結構、資料放哪裡、App 之間共用什麼。各 App 自己的細節在 `docs/apps/<app>.md`。數字是 2026-12-17 的審計結果（`docs/quality/baseline.md`）。

## 總覽

- 一個 repo、十一個 App（加上只有 workflow 的 HealthMi），**每個 App 都是獨立的 XcodeGen 專案**，各自一個資料夾、一個 `project.yml`、一個 workflow，各自發佈 IPA。
- **App 之間沒有共用的 Swift 模組**。這是刻意的：每個 App 要能單獨編譯、單獨側載，改一個 App 不會弄壞別的。需要同樣的功能時照同樣的模式各寫一份，或依規定原封不動複製（見「規定要一模一樣的副本」）。要建跨 App 共用套件，先寫 ADR、問使用者。
- 可以在 Linux 測試的邏輯放在各 App 自己的**純 Swift 套件**（不准 import UIKit／SwiftUI／SwiftData），CI 在 ubuntu 跑 `swift test`：

| 套件 | 屬於 | 內容 |
|---|---|---|
| `Packages/FootprintCore` | Toolbox | OSM 解析、路網、地圖匹配、GPX、時間軸 |
| `DrivePlayer/Packages/Core` | DrivePlayer | 規格解析、字幕、TrueHD 解碼、MP4 改寫 |
| `Atmos/Packages/AtmosCore` | Atmos | 格點座標、雷達外延、降雨狀態機、鄉鎮資料 |
| `AIHub/Packages/HubKit` | AI Hub | 模型、ISO 8601、API Client、Auth、時間格式 |

## 各 App 的技術設定

改這張表的任何一欄（Swift 語言模式、最低 iOS、Bundle ID、extension）都要使用者同意。

| App | Swift 語言模式 | 最低 iOS | Bundle ID | Extension | 資料 |
|---|---|---|---|---|---|
| Toolbox | 5 | 26 | `com.eason3436.toolbox` | — | 檔案（Documents、Application Support） |
| Screenshots | 6（complete） | 27 | `com.eason3436.screenshots` | ShareExtension | SwiftData（App Group `Database/Screenshots.store`） |
| Recap | 5（刻意，見 `docs/apps/recap.md`） | 27 | `com.eason3436.recap` | Widget | JSON（Documents）、音檔 |
| Ledger | 5 | 27 | `com.eason3436.ledger` | — | SwiftData（**預設位置，技術債 TD-01**） |
| LedgerMagnet | 5 | 27 | `com.eason3436.ledger.magnet` | — | SwiftData（**預設位置，技術債 TD-01**） |
| LiveContainer | 上游（Objective-C／Swift 混合） | 上游 | `com.kdt.livecontainer` | App Intents、LiveActivityWidget | 上游 |
| EnRecall（Lexi） | 5 | 27 | `com.eason3436.enrecall` | — | SwiftData（Application Support `EnRecall.store`） |
| Sweep | 5 | 27 | `com.eason3436.sweep` | — | SwiftData（Application Support `Sweep.store`） |
| DrivePlayer | 6（complete） | 18 | `com.yueze.driveplayer` | — | SwiftData（Application Support `DrivePlayer.store`） |
| Atmos | 5（AtmosCore 是 6） | 26 | `com.void.atmos` | — | JSON（Application Support `Atmos/`） |
| AI Hub | 6（complete） | 26 | `com.eason3436.aihub` | — | 資料在後端；登入資訊在鑰匙圈、介面設定在 UserDefaults |

## 資料夾分層

各 App 的第一層資料夾大致是同一套分層，**依賴方向由上往下**：

```
App（進入點、組裝）
  ↓
Views／Features／UI（畫面）
  ↓
Services、AI、Audio、Speech、Player、Streaming、Metadata…（功能邏輯、外部服務）
  ↓
Models／Data（資料模型、存放）
  ↓
DesignSystem（顏色、元件，給畫面用）     純 Swift 套件（最底層，不依賴 App）
```

- **下層不要引用上層的型別**：Services／Models 不要用 View 裡定義的型別。需要共用的型別放到下層（例如 Models）。目前違反的地方列在 `docs/quality/tech-debt.md`（TD-09），新程式不要再加。
- `App/`、`Debug/` 是組裝點，可以引用任何一層。
- 審計會列出資料夾之間的循環依賴（`python3 scripts/quality/quality.py audit`）。現有的循環不要求重構；新程式不要讓它變大。

## 資料存放規則

- **SwiftData 一定指定 `url:`**，放在 App 自己 Application Support（或 App 自己的 App Group）裡、有 App 名稱的檔案。不給 url 的 `ModelConfiguration`／`.modelContainer(for:)` 會放進 App Group 的 `default.store`，在 LiveContainer 裡所有 App 共用同一個檔案，會互相把資料表遷移掉（2026-11-18 EnRecall、Sweep 掉過資料）。範本：`EnRecall/EnRecall/App/AppDatabase.swift`。`quality.py check` 會擋（SW305）。
- 改 SwiftData 模型要能開舊的 store（新欄位給預設值或 optional）；有升級測試的 App（EnRecall `Tests/MigrationTests.swift`）照樣加測試。
- 金鑰、token、使用者輸入的 API Key 只放**鑰匙圈**；不放 UserDefaults、不進 IPA、不進 repo。
- UserDefaults、鑰匙圈的**鍵名不要改**（改了舊資料就讀不到）；真的要改就寫遷移。
- 使用者私人資料（足跡、錄音、照片、帳本）不能放進 repo 或測試 fixture；測試只用程式產生的假資料。

## LiveContainer 整合

使用者把多數 App 裝在 LiveContainer（LC）裡跑，所以通知、即時動態、小工具、捷徑都要經過 LC：

- **即時動態**：App 用通用格式 `LCLiveActivityAttributes` 開即時動態，由 LC 的 `LiveContainer/LiveActivityWidget/` 畫。欄位只能加、而且都要是 optional（新舊副本互通），加了要同步所有副本和 `LiveContainer/README.md` 的欄位表。
- **小工具**：App 把 `LCWidgetSnapshot` 寫到 LC 的 App Group `LCWidgets/`，由 LC 的通用小工具畫。
- **捷徑**：LC 的 App Intents 把 JSON 放到 `<guest home>/Library/LCShortcutInbox/`，App 回到前景時讀（Ledger `Services/LiveContainerInbox.swift`）。
- 格式細節在 `docs/api-contracts.md`。

### 規定要一模一樣的副本

這些檔案要逐位元相同，第一個是正本。改了全部一起改；`quality.py check` 會擋（C501），`livecontainer.yml` 也會比對。

| 正本 | 副本 |
|---|---|
| `LiveContainer/overlay/LiveContainerSwiftUI/LCLiveActivityAttributes.swift` | `Recap/Recap/Services/LCLiveActivityAttributes.swift`、`Toolbox/LiveContainer/LCLiveActivityAttributes.swift`、`Atmos/Atmos/Services/LiveContainer/LCLiveActivityAttributes.swift` |
| `LiveContainer/LiveActivityWidget/LCWidgetSnapshot.swift` | `EnRecall/EnRecall/Services/LiveContainer/LCWidgetSnapshot.swift`、`Atmos/Atmos/Services/LiveContainer/LCWidgetSnapshot.swift` |

### Ledger 與 LedgerMagnet

`LedgerMagnet/` 是 2026-11-13 從 `Ledger/`（1.16.1）整包複製的另一個 App，之後兩邊各自修改，**修正不會自動同步**。兩邊共有約 67 個同名檔案、1.8 萬行（審計的「分支差異」一節列出不同的檔案）。修 Ledger 的 bug 時看一下 LedgerMagnet 有沒有同樣的問題，要不要一起修問使用者。

## 外部服務

網址、專案 ref、金鑰都不在 repo（見 `AGENTS.md`「公開 repo 與權限」）。

| 服務 | 誰用 | 怎麼接 |
|---|---|---|
| AI Hub 的 Supabase 後端（`ai-hub-ios`、`recap-sync` 等 Edge Function） | AI Hub、Recap | 使用者在 App 設定貼網址；token 在鑰匙圈 |
| iOS 後端 Supabase（`enrecall-packs`、`enrecall-mcp`、`claude-proxy`） | EnRecall | 網址、anon key 在 Actions Secrets；下載密碼在鑰匙圈 |
| 使用者自己的 Supabase（`ledger_*` RPC） | Ledger | 使用者在 App 設定貼網址；網址、key、Token 在鑰匙圈；手機要先由管理員登記 |
| Claude API | Recap（使用者自己的 Key）、EnRecall（經 `claude-proxy`） | URLSession 直接打 Messages API |
| Gemini、Groq | Recap | 免費額度，使用者自己的 Key |
| Google Drive、TMDB | DrivePlayer | GoogleSignIn-iOS；TMDB Key 在鑰匙圈 |
| 中央氣象署、環境部 | Atmos | 公開 S3；授權碼在鑰匙圈 |
| Yahoo Finance | Ledger | 公開報價 |
| Overpass（OSM） | Toolbox 足跡修復 | 使用者確認後才連，只送方格範圍 |

不用 supabase-swift 之類的 SDK，網路都用 URLSession（DrivePlayer 的 GoogleSignIn-iOS 是唯一例外）。

## 已經有的實作（動手前先看）

各 App 是獨立專案，下面這些不能直接 import，但要寫同樣的東西時**照這些的做法**，不要再發明一套。用 `git grep` 找更多。

| 需要 | 參考 |
|---|---|
| SwiftData 容器（指定位置、從舊位置搬家、預覽用 in-memory） | `EnRecall/EnRecall/App/AppDatabase.swift`、`Sweep/Sweep/App/AppDatabase.swift`、`DrivePlayer/App/Data/AppDatabase.swift` |
| 鑰匙圈存取 | `DrivePlayer/App/Util/Keychain.swift`、`Atmos/Atmos/Services/Keys.swift`、`AIHub/AIHub/Core/Auth/KeychainSessionStorage.swift` |
| 偵測在 LiveContainer 裡、寫 LC 的 App Group | `EnRecall/EnRecall/Services/LiveContainer/LiveContainerBridge.swift`、`Atmos/Atmos/Services/LiveContainer/LiveContainerBridge.swift` |
| 即時動態（LC 通用格式） | `Recap/Recap/Services/LiveActivityManager.swift` |
| 小工具快照 | `EnRecall/EnRecall/Services/LiveContainer/HomeWidgetPublisher.swift`、`Atmos/Atmos/Services/WidgetPublisher.swift` |
| 更新日誌頁 | 各 App 的 `ChangelogView.swift`（路徑在 `docs/apps/<app>.md`） |
| 配色主題 | `Recap/Recap/Views/Theme.swift`、`EnRecall/EnRecall/DesignSystem/Theme.swift`、`Ledger/Ledger/Models/Theme.swift`（見 `docs/design-system.md`） |
| 文件掃描動畫（字元矩陣＋掃描線）、匯入預覽 | `Ledger/Ledger/DocumentProcessing/`（說明見 `docs/apps/ledger.md`） |
| 觸覺回饋 | `Ledger/Ledger/Services/Haptics.swift`、`Recap/Recap/Services/Haptics.swift` |
| Claude Messages API（串流、背景傳輸） | `Recap/Recap/AI/ClaudeClient.swift`、`EnRecall/EnRecall/Features/Assistant/Claude/ClaudeClient.swift`、`AssistantTransport.swift` |
| Markdown 顯示 | `AIHub/AIHub/DesignSystem/MarkdownView.swift` |
| 寬鬆 JSON 解碼 | `AIHub/Packages/HubKit/Sources/HubKit/Models/JSONReader.swift` |
| 相對時間顯示 | `AIHub/Packages/HubKit/Sources/HubKit/Utilities/AdaptiveTime.swift` |
| HTML 印成 PDF | `EnRecall/EnRecall/Services/Handout/PDFRenderer.swift` |
| 發音 | `EnRecall/EnRecall/Services/SpeechService.swift` |
| 圖片快取 | `DrivePlayer/App/Util/ImageCache.swift` |
| 完整備份還原 | `Recap/Recap/Services/BackupManager.swift` |
