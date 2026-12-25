# API 與資料契約

App 和外部（另一個 App、LiveContainer、後端、使用者的檔案）之間的格式。**改這些之前先讀這份**：對面的程式不一定在這個 repo、不一定同時更新，使用者手上也有舊版的資料。

每一項只寫「正本在哪裡」和「不能破壞的規則」；欄位細節以正本為準，不在這裡重抄一份。網址、專案 ref、金鑰不寫在 repo。

## 共同規則

- **只加不改**：新欄位一律 optional 或有預設值；不改名、不改型別、不刪欄位。真的要改就加版本號，新舊兩種都要能讀。
- **解碼要寬鬆**：讀外部資料時，不認得的欄位略過、缺的欄位用預設值，不要整筆丟掉（範例：`AIHub/Packages/HubKit/Sources/HubKit/Models/JSONReader.swift`、`EnRecall/EnRecall/Models/CardDetail.swift`）。
- 契約改了：同一個 PR 更新正本文件、這份的對照、相關測試；影響後端的寫 ADR，再建 AI Hub 任務交給能部署的 AI（這個 repo 的 AI 不改正式部署）。

## LiveContainer 與 App 之間

| 契約 | 正本 | 規則 |
|---|---|---|
| 即時動態 `LCLiveActivityAttributes` | `LiveContainer/overlay/LiveContainerSwiftUI/LCLiveActivityAttributes.swift`，欄位表在 `LiveContainer/README.md`「即時動態」 | ActivityKit 用**型別名稱**配對，名字和欄位不能改；除了 `title` 都是 optional；加欄位要同步三個副本（`docs/architecture.md`）、LC 的 widget 和 README 欄位表 |
| 小工具快照 `LCWidgetSnapshot` | `LiveContainer/LiveActivityWidget/LCWidgetSnapshot.swift`，說明在 `LiveContainer/README.md`「主畫面／鎖定畫面小工具」 | 寫在 LC App Group 的 `LCWidgets/`；有 `version` 欄位；副本要一模一樣 |
| 捷徑收件匣 `LCShortcutInbox` | `LiveContainer/README.md`「收件匣格式」 | 檔名 `<毫秒時間>-<uuid>.json`，App 回前景時依檔名排序處理、處理完刪除；`action` 字串（例如 `ledger.logNotification`）是公開介面，不要改名；讀取端在 `Ledger/Ledger/Services/LiveContainerInbox.swift` |

## App 檔案格式（使用者會留著舊檔）

| 格式 | 正本 | 規則 |
|---|---|---|
| Toolbox 功能包（JSON） | 根目錄 `README.md`「功能包格式」、`Toolbox/Engine/` | 已發出去的功能包要繼續能裝；積木的 id 和參數名不改 |
| 足跡修復 GPX | `docs/apps/toolbox.md`、`Packages/FootprintCore` | 命名空間 `urn:toolbox:footprint-repair:v1`（可關掉標記）；**原始點的時間字串原樣寫回、絕不修改** |
| Recap 完整備份 `.recapbackup` | `Recap/Recap/Services/BackupManager.swift` | 新版要能還原舊版的備份 |
| Ledger Cashew `.sql` 匯入、`記帳同步.json` | `Ledger/Ledger/Services/` | 同步只合併新增 |
| Ledger 帳單 CSV（含 App 自己匯出的 CSV） | `Ledger/Ledger/DocumentProcessing/Import/StatementParser.swift`、`Backup.exportCSV` | 認欄位名稱，名稱只加不減；App 匯出的格式要能原樣讀回來 |
| EnRecall 單字包（`.json.gz`） | `EnRecall/EnRecall/Services/PackLibrary.swift`、`PackInstaller.contentFormat` | 改內容格式就把 `contentFormat` 加 1，App 會在背景重裝、不動 FSRS 進度 |

## 後端（Supabase Edge Function 與 RPC）

後端由別的 AI 部署，**這個 repo 的 AI 不改正式部署、不改資料表**。App 端要配合新欄位時，照「共同規則」寬鬆解碼。

| 後端 | 誰用 | 規格（正本） | 要注意 |
|---|---|---|---|
| `ai-hub-ios`（AI Hub 原生 API，action 形式：overview、workspace、agents、agent_update、記憶、任務…） | AI Hub | `AIHub/README.md`、`AIHub/Packages/HubKit/Sources/HubKit/Networking/`、未來功能 `AIHub/docs/WORKSPACE-2.0-BACKEND.md` | 401 刷新一次、403 不重試；寫入不自動重試；409 重新讀取不覆蓋；V3–V5 回應格式還沒比對過，解碼全部寬鬆 |
| `recap-sync`（課堂同步到 AI Hub） | Recap | `Recap/Recap/Services/AIHubPayload.swift`（白名單欄位）、`docs/apps/recap.md` 1.8.0 | **只送課堂**，不送音檔、原文 `transcript`、日常錄音；校正版一定附 `transcript_version`；外層 `{"lectures":[…]}`，一批最多 20 堂 |
| `recap_claim`（RPC，綁 Token） | Recap | `Recap/Recap/Services/AIHubSync.swift` | UserDefaults／鑰匙圈鍵名 `syncServerURL`、`syncAPIKey`、`syncToken` 不改 |
| `ledger_claim`、`ledger_binding_status`、`ledger_push`、`ledger_reset`、`ledger_disconnect`（RPC，綁 Token） | Ledger | `Ledger/supabase/schema.sql`、`Ledger/supabase/README.md` | `ledger_claim` 只查不登記，登記由管理員做；登記碼＝Token 的 SHA-256 小寫十六進位；`ledger_binding_status` 可能還沒部署，404 時 App 照樣能用；鑰匙圈服務名與項目 `url`、`apiKey`、`token` 不改 |
| `enrecall-packs`（單字包下載） | EnRecall | `EnRecall/supabase/DEPLOY-6.md`、`DEPLOY-7.md` | 帶使用者輸入的下載密碼；單字庫只讀 iOS 後端自己的私有 bucket |
| `enrecall-mcp`、`ios_inbox`、`ios_devices`、配對碼 RPC、`ios_push_snapshot` | EnRecall、Claude 的 MCP 連接器 | `EnRecall/supabase/DEPLOY.md`、`DEPLOY-3.md`～`DEPLOY-5.md` | MCP 工具名稱和參數是使用者在 Claude 用的介面，App 內助理的工具也同名同參數，不要改 |
| `claude-proxy` | EnRecall 助理 | `EnRecall/supabase/DEPLOY-9.md`、`EnRecall/supabase/functions/claude-proxy/index.ts` | API Key 不在 App；對話紀錄只能往後加（thinking 區塊原樣送回） |

使用者既有的 EnRecall Supabase 專案（網頁／Android 版）**不屬於任何契約**：不能讀、不能寫。

## 第三方公開 API

| API | 誰用 | 正本 |
|---|---|---|
| 中央氣象署公開資料（S3、fileapi）、環境部 | Atmos | `Atmos/docs/PHASE0.md`、`Atmos/docs/datasets.json` |
| Google Drive v3、TMDB | DrivePlayer | `DrivePlayer/README.md` |
| Yahoo Finance 報價 | Ledger | `Ledger/Ledger/Services/` |
| Overpass（OSM） | Toolbox 足跡修復 | `Toolbox/Footprint/RoadSources.swift`（使用者確認後才連，只送方格範圍、不送足跡） |
| Claude Messages API、Gemini、Groq | Recap、EnRecall | `Recap/Recap/AI/`、`EnRecall/EnRecall/Features/Assistant/Claude/` |
