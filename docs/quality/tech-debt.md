# 技術債

2026-12-17 第一次全 repo 審計整理出來的清單（數字在 `docs/quality/baseline.md`）。新程式由 `quality.py check` 擋，這裡是**已經存在**的問題，依優先度慢慢處理。

- **P1**：可能掉資料、發錯版本或有資安風險，下次有空就處理（都要先問使用者）。
- **P2**：影響建置可靠度或維護，排進計畫。
- **P3**：改到那段程式時順便處理；不要為了這些專門大改。

處理方式：開 AI Hub 任務（dedupe_key `ai-hub:collab:ios:<app>:<主題>` 或 `ai-hub:collab:claude-code:<主題>`）→ 修 → 把那項移到最下面「已處理」，寫日期和 PR。新發現的問題照同樣格式加在對應的優先度下面，編號接著最後一號。

## P1

### TD-01　Ledger、LedgerMagnet 的 SwiftData 存在預設位置

- 位置：`Ledger/Ledger/Models/Store.swift`、`LedgerMagnet/Ledger/Models/Store.swift`：`ModelConfiguration("Ledger", schema: schema)`，沒有 `url:`。
- 影響：在 LiveContainer 裡，App 的預設位置是 LC 的 App Group。兩個 App 都叫 `Ledger`，會開到**同一個檔案**；跟 2026-11-18 EnRecall、Sweep 掉資料是同一類問題（`docs/adr/0006-swiftdata-store-location.md`）。
- 建議：照 `EnRecall/EnRecall/App/AppDatabase.swift` 改成 Application Support 裡的 `Ledger.store`、`LedgerMagnet.store`，啟動時從舊位置搬家（先確認舊檔屬於哪個 App）。要使用者同意、先備份、實機確認資料還在；兩個 App 分開處理。

### TD-02　分支 push 會覆蓋正式 release

- 位置：`recap.yml`、`ledger.yml`、`ledger-magnet.yml`、`enrecall.yml`、`sweep.yml`、`driveplayer.yml`、`atmos.yml`、`screenshots.yml`、`livecontainer.yml`、`healthmi.yml` 的發佈步驟沒有限制分支（`build.yml`、`aihub.yml` 已經限 main）。
- 影響：在任何分支 push 那個 App 的改動，`*-latest` 就變成那個分支的版本；使用者更新時會裝到還沒合併的程式。2026-12-14 AI Hub 發生過。
- 建議：照 `aihub.yml` 在發佈步驟加 `if: github.ref == 'refs/heads/main'`，分支的 IPA 改放 Actions artifact。一次改一個 workflow，改完確認 main 的 release 正常（`docs/adr/0004-leave-release-workflows.md`）。

## P2

### TD-03　單元測試失敗也會發佈

- 位置：`recap.yml:68`、`enrecall.yml:121`、`ledger.yml:87`、`ledger-magnet.yml:87`、`screenshots.yml:70`、`sweep.yml:87` 的單元測試，`aihub.yml:185` 的 UI 測試，都是 `continue-on-error: true`。
- 影響：測試壞了不會擋發佈，回歸錯誤直接到使用者手上；也沒人注意到測試已經壞掉。
- 建議：先確認各 App 的測試目前都會過，再一個一個拿掉 `continue-on-error`（UI 測試可以保留，但結果要出現在 Summary）。

### TD-04　workflow 輸入直接放進 shell

- 位置：`healthmi.yml:29`、`livecontainer.yml:43`：`REF="${{ github.event.inputs.ref || … }}"`（zizmor template-injection，High）。
- 影響：只有有寫入權限的人能手動觸發，實際風險低；但這是常見的注入寫法，被複製到別的 workflow 就危險。
- 建議：改成 `env: REF: ${{ github.event.inputs.ref || '…' }}`，`run` 裡用 `"$REF"`。

### TD-05　workflow 權限太大、checkout 留著憑證

- 位置：全部 12 個發佈用 workflow：最上層 `permissions: contents: write`；`actions/checkout` 沒有 `persist-credentials: false`（zizmor excessive-permissions 4、artipacked 16）。
- 影響：建置過程中任何步驟（包括上游的 build script）都拿得到能寫 repo 的 token。
- 建議：最上層 `contents: read`，只有發佈 release 的 job 給 `contents: write`；checkout 加 `persist-credentials: false`（發佈用 `gh` 時另外給 `GH_TOKEN`）。

### TD-06　第三方套件釘在分支

- 位置：`Jakubantalik/Libraries.dev`（`branch: main`）：`EnRecall/project.yml`、`Ledger/project.yml`、`LedgerMagnet/project.yml`、`Recap/project.yml`。repo 沒有提交 `Package.resolved`。
- 影響：上游一改，下一次建置就用新版，無法重現舊版本，也可能突然編譯失敗或行為改變。
- 建議：改成 `revision: <commit SHA>`（上游只有 main 分支有 `Package.swift`，所以釘 commit 而不是版本號），要更新時手動換 SHA。

### TD-07　Ledger 和 LedgerMagnet 越分越遠

- 位置：`Ledger/`、`LedgerMagnet/`：共有 67 個同名檔案、約 1.8 萬行；8 個已經不同，`Ledger/Ledger/Services/ReceiptLayoutParser.swift` 只有 Ledger 有。2026-11-13 複製後修正沒有同步。
- 影響：Ledger 修好的 bug，LedgerMagnet 還在；兩邊各改各的，之後更難同步。
- 建議：問使用者 LedgerMagnet 要不要跟著 Ledger 的修正。要的話每次修 Ledger 時把同樣的修正套到 LedgerMagnet（審計的「分支差異」一節列出不同的檔案）；不要的話在 `docs/apps/ledger-magnet.md` 寫明「凍結」。

## P3

### TD-08　強制解包、`try!`、隱式解包

- 非測試程式：強制解包 125（Ledger 33、LedgerMagnet 28、Toolbox 15、DrivePlayer 13、AI Hub 12、Recap 12、Atmos 7…）、`try!` 13、隱式解包 2。
- 建議：改到那一行時順便改（新的已經被 SW301／SW303／SW304 擋）。

### TD-09　下層引用畫面的型別

- Recap：`AI` → `Views`（`SegmentRoute`）、`Models` → `Views`（`TimetableEntry`）；Ledger：`Services` → `Views`（`AmountInputLogic`、`PriceRange`）；EnRecall：`Services` → `Features`（`ChatSession`）；DrivePlayer：`Data` → `UI`（`DriveFolderRef`）；AI Hub：`Core` → `DesignSystem`（`HubLogoMark`、`HubSpacing`）。
- 建議：改到那些型別時，把它搬到下層（例如 Models），不要專門搬。

### TD-10　資料夾之間的循環依賴

- Toolbox `Engine`⇄`Operations`；Screenshots `Models`⇄`Services`；Recap `AI`、`Audio`、`Intents`、`Models`、`Services`、`Speech`、`Views` 互相引用；Ledger `Services`⇄`Views`；EnRecall `DesignSystem`、`Features`、`Models`、`Services`；DrivePlayer `Data`、`Metadata`、`Player`、`UI`；AI Hub `Core`⇄`DesignSystem`。
- 建議：不要求重構；新程式不要讓循環變大（審計每週比較）。

### TD-11　過大的檔案（800 行以上）

- `AIHub/Packages/HubKit/Sources/HubKit/Models/CollaborationTask.swift`（1049）、`Recap/Recap/Views/SettingsView.swift`（1009）、DrivePlayer `TrueHDDecoder.swift`（932，FFmpeg 移植）、`Recap/Recap/Views/LectureViews.swift`（915）、EnRecall `WordDetailSheet.swift`（904）、Toolbox `MoreMediaOperations.swift`（828）、`Recap/Recap/Services/ProcessingQueue.swift`（804）。
- 建議：要在那個檔案做大改動時再拆；只是小修正就不要拆。

### TD-12　沒用到的程式

- 確認過的：AI Hub `LoginView` 的 `backend`、Recap `TodayView` 的 `SegmentRow`／`LectureRow`、EnRecall `ExamCountsLine`。另有 15 個只出現一次的私有成員（沒逐一確認：property wrapper，例如 `@UIApplicationDelegateAdaptor`、`@Environment`，只宣告也有作用）。
- 建議：刪之前在 CI 編譯確認；一次一個 App。

### TD-13　Python 腳本的 ruff 問題

- `Atmos/tools/hindcast.py`（F401）、`EnRecall/scripts/palettes.py`、`Atmos/tools/make_fixtures.py`（E741×3、E401、B905）。
- 建議：改到那個腳本時一起修。

### TD-14　文件指到不存在的檔案

- `EnRecall/supabase/DEPLOY.md` 第 203、373 行寫的 enrecall-mcp 原始碼路徑不在 repo（那個 Edge Function 由別的 AI 部署，原始碼沒放進來）。
- 提到已刪除的檔案時不要用反引號包檔名，審計才不會一直列出（例如 `docs/apps/recap.md` 的 RecapSync.swift）。
- 建議：DEPLOY.md 註明原始碼不在 repo，或把原始碼放進來（不能有網址、金鑰）。

### TD-15　SVGPath 沒有記錄

- `nicklockwood/SVGPath`（1.3.1）在 `Ledger/project.yml`、`LedgerMagnet/project.yml`，但規範只記了 PulsoIcon 和 DistortionWavesKit 的例外。
- 建議：問使用者後補一份 ADR，寫明用途（`Vendor/PulsoIcon/PulsoIconView.swift` 用它解析 PulsoIcon 的 SVG 路徑）和授權。

### TD-16　Swift 格式不一致

- swift-format 的格式差異上千筆（縮排 5840、換行 2480），很多檔案一行多個敘述、用分號。
- 建議：不要整批格式化（會讓 git blame 失效、跟其他分支衝突）。新程式照 `.editorconfig`；某個 App 真的要統一時寫 ADR，一個 App 一個 PR，PR 裡只有格式化。

### TD-17　跨 App 的重複程式

- 重複比例 0.81%（14 處）：最大的是 EnRecall↔Sweep `AppDatabase`（49 行，刻意照抄的範本）、AI Hub `MarkdownView`↔Ledger 元件（45 行）、Atmos↔EnRecall `LiveContainerBridge`（33 行）。Ledger↔LedgerMagnet 另外追蹤（TD-07）。
- 建議：照 `docs/adr/0005-independent-apps.md` 接受；修其中一份的 bug 時，記得看另一份。

### TD-18　需要留意的並行寫法

- `Task.detached` 31、`@unchecked Sendable` 25、`nonisolated(unsafe)` 8、`DispatchQueue` 11、`String(format:)` 46（各 App 的數字在 `docs/quality/baseline.md`）。
- 建議：哪天要把某個 Swift 5 的 App 改成 Swift 6 模式時一起看（改語言模式要使用者同意）；新的 `@unchecked Sendable` 要寫原因（SW306）。

### TD-19　Edge Function 的 TypeScript 沒有 lint

- `EnRecall/supabase/functions/claude-proxy/index.ts`（Deno）只有機密掃描。
- 建議：要改這個檔案時，在 `quality.yml` 加 `deno lint`。

## 已處理

（還沒有。修好的項目移到這裡，寫「YYYY-MM-DD，PR #NN」。）
