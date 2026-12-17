# 技術債基準（自動產生）

由 `python3 scripts/quality/quality.py audit --write` 產生；量測的 commit：`806b845`，日期：2026-12-17。不要手改，要更新就重跑。人寫的分析與處理計畫在 `docs/quality/tech-debt.md`。

## 各 App 規模與測試

| App | Swift 檔 | 行數（不含測試） | 程式行 | 測試檔 | 測試案例 | ≥500 行的檔 | Swift | 最低 iOS | 嚴格併發 |
|---|---:|---:|---:|---:|---:|---:|---|---|---|
| Toolbox | 58 | 13,710 | 11,688 | 3 | 38 | 6 | 5.0 | 26.0 | - |
| Screenshots | 28 | 3,903 | 3,372 | 1 | 22 | 0 | 6.0 | 27.0 | complete |
| Recap | 60 | 14,785 | 12,648 | 3 | 36 | 5 | 5.0 | 27.0 | - |
| Ledger | 64 | 16,684 | 14,710 | 2 | 25 | 7 | 5.0 | 27.0 | - |
| LedgerMagnet | 67 | 16,996 | 14,979 | 2 | 20 | 8 | 5.0 | 27.0 | - |
| LiveContainer | 6 | 1,892 | 1,488 | 1 | 0 | 0 | 5.0 | 17.0 | - |
| EnRecall | 103 | 21,571 | 17,553 | 5 | 92 | 8 | 5.0 | 27.0 | - |
| Sweep | 32 | 3,971 | 3,359 | 1 | 16 | 0 | 5.0 | 27.0 | - |
| DrivePlayer | 63 | 11,672 | 9,911 | 7 | 100 | 3 | 6.0 | 18.0 | complete |
| Atmos | 33 | 3,969 | 3,222 | 8 | 57 | 0 | 5.0 | 26.0 | - |
| AIHub | 97 | 21,989 | 19,134 | 15 | 267 | 9 | 6.0 | 26.0 | complete |

測試案例＝`func test…` 與 `@Test` 的數量（含 SwiftPM 套件）。

## 風險寫法（非測試程式，出現次數）

| App | `force_try` | `force_cast` | `fatal_error` | `unchecked_sendable` | `nonisolated_unsafe` | `dispatch_queue` | `task_detached` | `sleep_nanoseconds` | `foreground_color` | `string_format` | `print` |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Toolbox | 2 | 0 | 0 | 10 | 0 | 0 | 7 | 2 | 0 | 15 | 1 |
| Screenshots | 1 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 0 | 0 |
| Recap | 0 | 0 | 0 | 4 | 6 | 0 | 5 | 0 | 0 | 9 | 0 |
| Ledger | 0 | 0 | 1 | 0 | 0 | 5 | 1 | 0 | 0 | 7 | 0 |
| LedgerMagnet | 0 | 0 | 1 | 0 | 0 | 5 | 1 | 0 | 0 | 7 | 0 |
| LiveContainer | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 4 | 0 | 0 |
| EnRecall | 6 | 0 | 0 | 1 | 0 | 0 | 9 | 0 | 0 | 3 | 1 |
| Sweep | 2 | 1 | 0 | 0 | 0 | 1 | 5 | 0 | 0 | 1 | 0 |
| DrivePlayer | 2 | 0 | 3 | 3 | 1 | 0 | 1 | 0 | 0 | 2 | 0 |
| Atmos | 0 | 0 | 0 | 2 | 0 | 0 | 0 | 0 | 0 | 2 | 0 |
| AIHub | 0 | 0 | 0 | 5 | 0 | 0 | 2 | 0 | 0 | 0 | 0 |

- `force_try`：try!：失敗就當掉
- `force_cast`：as!：轉型失敗就當掉
- `fatal_error`：fatalError()
- `unchecked_sendable`：@unchecked Sendable：自己保證執行緒安全
- `nonisolated_unsafe`：nonisolated(unsafe)
- `dispatch_queue`：GCD（swiftui-pro 建議改 Swift Concurrency）
- `task_detached`：Task.detached（要確認是必要的）
- `sleep_nanoseconds`：Task.sleep(nanoseconds:)（舊 API）
- `foreground_color`：.foregroundColor()（已棄用）
- `string_format`：String(format:)（swiftui-pro 建議 FormatStyle）
- `print`：print()（正式版不該留）

### swift-format（AST 判斷）

| App | 強制解包／轉型 | try! | 隱式解包型別 |
|---|---:|---:|---:|
| AIHub | 12 | 0 | 0 |
| Atmos | 7 | 0 | 0 |
| DrivePlayer | 13 | 2 | 1 |
| EnRecall | 0 | 6 | 1 |
| Ledger | 33 | 0 | 0 |
| LedgerMagnet | 28 | 0 | 0 |
| LiveContainer | 2 | 0 | 0 |
| Recap | 12 | 0 | 0 |
| Screenshots | 2 | 1 | 0 |
| Sweep | 1 | 2 | 0 |
| Toolbox | 15 | 2 | 0 |

## 大檔案（≥800 行，非測試）

- `AIHub/Packages/HubKit/Sources/HubKit/Models/CollaborationTask.swift`：1049 行
- `Recap/Recap/Views/SettingsView.swift`：1009 行
- `DrivePlayer/Packages/Core/Sources/Core/TrueHD/TrueHDDecoder.swift`：932 行
- `Recap/Recap/Views/LectureViews.swift`：915 行
- `EnRecall/EnRecall/Features/Dictionary/WordDetailSheet.swift`：904 行
- `Toolbox/Operations/MoreMediaOperations.swift`：828 行
- `Recap/Recap/Services/ProcessingQueue.swift`：804 行

## 重複程式碼

Swift，不含 LedgerMagnet（整包複製，另列）與 vendor；最少 10 行／80 token：989／121,541 行（0.81%），14 組。

- 49 行：`EnRecall/EnRecall/App/AppDatabase.swift:15` ↔ `Sweep/Sweep/App/AppDatabase.swift:15`
- 45 行：`AIHub/AIHub/DesignSystem/MarkdownView.swift:155` ↔ `Ledger/Ledger/Views/Components/Components.swift:200`
- 33 行：`Atmos/Atmos/Services/LiveContainer/LiveContainerBridge.swift:1` ↔ `EnRecall/EnRecall/Services/LiveContainer/LiveContainerBridge.swift:1`
- 18 行：`Screenshots/Screenshots/Services/ThumbnailService.swift:32` ↔ `Sweep/Sweep/Services/ImageLoader.swift:34`
- 17 行：`EnRecall/EnRecall/DesignSystem/Components/Basics.swift:258` ↔ `Ledger/Ledger/Views/Components/Components.swift:214`
- 14 行：`AIHub/AIHub/Features/Tasks/TaskBoardView.swift:66` ↔ `AIHub/AIHub/Features/Tasks/TaskCenterView.swift:331`
- 14 行：`AIHub/Packages/HubKit/Tests/HubKitTests/APIClientTests.swift:221` ↔ `AIHub/Packages/HubKit/Tests/HubKitTests/AgentManagementTests.swift:291`
- 14 行：`EnRecall/EnRecall/DesignSystem/Components/DetailTabs.swift:321` ↔ `EnRecall/EnRecall/DesignSystem/Components/DetailTabs.swift:303`
- 14 行：`Ledger/Ledger/Views/Assets/AssetDetailView.swift:298` ↔ `Ledger/Ledger/Views/Components/ChartCards.swift:87`
- 13 行：`DrivePlayer/App/Data/Models.swift:238` ↔ `DrivePlayer/App/Data/Models.swift:157`
- 12 行：`AIHub/AIHub/Features/Memories/MemoryLibraryView.swift:532` ↔ `AIHub/AIHub/Features/Tasks/TaskCenterView.swift:339`
- 12 行：`Recap/Recap/Views/AudioPlayerView.swift:253` ↔ `Recap/Recap/Views/AudioPlayerView.swift:80`
- 11 行：`AIHub/Packages/HubKit/Sources/HubKit/Models/WorkspaceDetail.swift:130` ↔ `AIHub/Packages/HubKit/Sources/HubKit/Models/WorkspaceDetail.swift:97`
- 11 行：`DrivePlayer/App/UI/Home/PosterGridView.swift:109` ↔ `DrivePlayer/App/UI/Home/PosterGridView.swift:91`

### Ledger ↔ LedgerMagnet（整包複製）

共用 67 個 Swift 檔、約 18,090 行；分叉後內容不同的檔案 8 個，只有 Ledger 有的 1 個，只有 LedgerMagnet 有的 4 個。

- 只有 Ledger：`Services/ReceiptLayoutParser.swift`
- 內容不同：`App/LedgerApp.swift`
- 內容不同：`Services/ReceiptService.swift`
- 內容不同：`Views/Components/Components.swift`
- 內容不同：`Views/Components/Header.swift`
- 內容不同：`Views/Settings/ChangelogView.swift`
- 內容不同：`Views/Settings/SettingsStyle.swift`
- 內容不同：`Views/Settings/SettingsView.swift`
- 內容不同：`Views/Transactions/EntriesView.swift`

## 可能沒用到的宣告（候選，要人工確認）

- `private`／`fileprivate` 宣告在檔案裡只出現一次：15 個
- 頂層型別在整個 App 只出現一次（已排除 App Intents、Widget 等系統會自己找的型別）：3 個

  - `AIHub/AIHub/Features/Login/LoginView.swift:11 var backend`
  - `AIHub/AIHub/Features/Memories/MemoriesView.swift:7 var store`
  - `DrivePlayer/App/UI/Home/CategoryViews.swift:107 var states`
  - `Ledger/Ledger/Views/Assets/AssetsView.swift:11 var groupNames`
  - `Ledger/Ledger/Views/Calendar/SpendingInsightView.swift:230 func miniBar`
  - `Ledger/Ledger/Views/Transactions/EntriesView.swift:30 var pieIncome`
  - `LedgerMagnet/Ledger/Views/Assets/AssetsView.swift:11 var groupNames`
  - `LedgerMagnet/Ledger/Views/Calendar/SpendingInsightView.swift:230 func miniBar`
  - `LedgerMagnet/Ledger/Views/Transactions/EntriesView.swift:30 var pieIncome`
  - `Recap/Recap/AI/LiveTranslator.swift:12 var fallbackSession`
  - `Recap/Recap/App/RecapApp.swift:5 var appDelegate`
  - `Recap/Recap/Views/ImportAudioView.swift:197 var settings`
  - `Recap/Recap/Views/LectureViews.swift:220 var subjectRow`
  - `Recap/Widget/RecapWidgets.swift:77 func symbol`
  - `Toolbox/Services/PhotoLibrary.swift:4 class Box`
  - `EnRecall/EnRecall/Features/Exam/ExamComponents.swift:107 struct ExamCountsLine`
  - `Recap/Recap/Views/TodayView.swift:454 struct SegmentRow`
  - `Recap/Recap/Views/TodayView.swift:486 struct LectureRow`

## 資料夾之間的依賴

同一個 App 內，資料夾之間的型別引用（同一個 Swift 模組，循環不會編譯失敗，但代表分層不清楚、改一處牽動多處）。循環不算 `App`（組合根，本來就引用各層）；「下層 → 介面層」＝Models／Services 之類引用 Views 的型別（括號是被引用的型別）。

- **Toolbox**：循環（不含 App 組合層）Engine ⇄ Operations。下層 → 介面層：無
- **Screenshots**：循環（不含 App 組合層）Models ⇄ Services。下層 → 介面層：無
- **Recap**：循環（不含 App 組合層）AI ⇄ Audio ⇄ Intents ⇄ Models ⇄ Services ⇄ Speech ⇄ Views。下層 → 介面層：AI → Views（SegmentRoute）；Models → Views（TimetableEntry）
- **Ledger**：循環（不含 App 組合層）Services ⇄ Views。下層 → 介面層：Services → Views（AmountInputLogic、PriceRange）
- **LedgerMagnet**：循環（不含 App 組合層）Magnet ⇄ Services ⇄ Views。下層 → 介面層：Services → Views（AmountInputLogic、PriceRange）
- **EnRecall**：循環（不含 App 組合層）DesignSystem ⇄ Features ⇄ Models ⇄ Services。下層 → 介面層：Services → Features（ChatSession）
- **Sweep**：循環（不含 App 組合層）無。下層 → 介面層：無
- **DrivePlayer**：循環（不含 App 組合層）Data ⇄ Metadata ⇄ Player ⇄ UI。下層 → 介面層：Data → UI（DriveFolderRef）
- **Atmos**：循環（不含 App 組合層）無。下層 → 介面層：無
- **AIHub**：循環（不含 App 組合層）Core ⇄ DesignSystem。下層 → 介面層：Core → DesignSystem（HubLogoMark、HubSpacing）

## CI workflow

| workflow | 觸發 | 權限 | 任何分支都會發佈 | 失敗不擋的步驟 | 未釘 SHA 的 action |
|---|---|---|---|---|---:|
| `aihub.yml` | push, workflow_dispatch | contents: write | 否 | UI tests (fixtures + screenshots) | 7 |
| `atmos.yml` | push, workflow_dispatch | contents: write | 是 | - | 4 |
| `build.yml` | push, workflow_dispatch | contents: write | 否 | - | 4 |
| `driveplayer.yml` | push, workflow_dispatch | contents: write | 是 | - | 4 |
| `enrecall.yml` | push, workflow_dispatch | contents: write | 是 | Unit tests (simulator) | 3 |
| `healthmi.yml` | push, workflow_dispatch | contents: write | 是 | - | 2 |
| `ledger-magnet.yml` | push, workflow_dispatch | contents: write | 是 | Unit tests (simulator) | 3 |
| `ledger.yml` | push, workflow_dispatch | contents: write | 是 | Unit tests (simulator) | 3 |
| `livecontainer.yml` | push, workflow_dispatch | contents: write | 是 | - | 2 |
| `quality.yml` | push, pull_request, workflow_dispatch, schedule | contents: read | 否 | - | 7 |
| `recap.yml` | push, pull_request, workflow_dispatch | contents: write | 是 | Unit tests (simulator) | 3 |
| `screenshots.yml` | workflow_dispatch | contents: write | 是 | Unit tests (simulator) | 3 |
| `sweep.yml` | push, workflow_dispatch | contents: write | 是 | Unit tests (simulator) | 3 |

## 其他工具

- actionlint：0 個問題（`xcode-27`、`macos-26` 是自訂 runner 標籤，設定在 `.github/actionlint.yaml`）
- zizmor（workflow 資安）：artipacked（Medium） 16、excessive-permissions（High） 4、template-injection（High） 2、template-injection（Informational） 3
- ruff（Python）：B905 1、E401 1、E741 3、F401 1
- gitleaks（目前檔案，不含歷史）：0 個

## 規範要求一模一樣的副本

- `LiveContainer/overlay/LiveContainerSwiftUI/LCLiveActivityAttributes.swift` 與 3 份副本：一致
- `LiveContainer/LiveActivityWidget/LCWidgetSnapshot.swift` 與 2 份副本：一致

## 文件裡指向不存在的路徑

- EnRecall/supabase/DEPLOY.md:203 `EnRecall/supabase/functions/enrecall-mcp/index.ts`
- EnRecall/supabase/DEPLOY.md:373 `EnRecall/supabase/functions/enrecall-mcp/index.ts`
