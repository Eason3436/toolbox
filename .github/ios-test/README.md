# 共用 iOS 測試框架

各 App 共用的模擬器測試、截圖、視覺回歸、錄影與報告。目前接入：**AI Hub**（試點）。

> 這裡的所有結果都是 **Simulator** 跑出來的，不是實體 iPhone。相機、感測器、耗電／發熱、掉幀、觸覺、動態島實際顯示、Liquid Glass 實際畫質、注音輸入、推播／背景工作、SideStore／LiveContainer 簽名與 App Group，都要在實機另外確認（`device.json` 的 `needs_real_device`，報告裡也會列）。

## 目錄

| 檔案 | 作用 |
|---|---|
| `device.json` | 統一的模擬器設定：iPhone 17 Pro Max、iOS 27.3（沒有就用最接近的並在報告註明）、zh-Hant-TW／台灣／Asia/Taipei、狀態列 9:41、不安全區、遮罩、比對門檻、要實機測的項目、動態文字樣式 |
| `swift/ToolboxUITestKit.swift` | UI 測試共用：存截圖＋元素樹（`<名稱>.png`、`<名稱>.tree.json`）、失敗畫面（`zz-failed-<測試>`）、錄影標記（`mark`）、`env-probe.json`（App 裡看到的語系、時區、螢幕） |
| `scripts/ios_test.py` | 唯一入口（CLI），子命令見下表 |
| `scripts/plan.py` | 依 git diff 分流（決定等級與要跑的測試） |
| `scripts/simulator.py` | 建立／開機／設定模擬器、錄影 |
| `scripts/xctest.py` | build-for-testing、test-without-building、解析 log、失敗分類 |
| `scripts/visual.py` | 視覺回歸：像素差、元素位置／大小、OCR 文字、排版檢查、Before/After/Diff 圖 |
| `scripts/media.py` | 錄影切章節、每個測試的影格拼圖（contact sheet）、OCR |
| `scripts/report.py` | 報告 JSON（`toolbox-ios-test-report/v1`）＋ Markdown |
| `scripts/store.py` | 從 Actions artifact／release 取前一版截圖、發佈報告 |
| `scripts/tools/*.swift` | 在 runner 上編譯的小工具：Vision OCR、影片取影格 |
| `scripts/tests/` | 框架自己的單元測試（ubuntu 上跑） |

Workflow：

- `.github/workflows/ios-test-app.yml`：**reusable workflow**，一個 App 一個 job，全部步驟都在這裡。App 的 workflow 用 `uses:` 呼叫。
- `.github/workflows/ios-test.yml`：中央 workflow。改到框架本身時先跑框架單元測試，再依分流挑受影響的 App；也可手動跑任何 App、任何等級，或核准視覺基準。

## 一次測試的流程

```
plan → setup（背景）∥ build（build-for-testing 一次，通用模擬器目的地、arm64）→ 等 setup → test（unit → ui-light → ui-dark… → gesture＋錄影，共用同一份編譯產物）
     → media（章節、拼圖、OCR）→ visual（和前一版比）→ report → 上傳 artifacts → publish 報告 → gate
```

- 模擬器第一次開機約 3 分鐘、設定外觀與狀態列約 2 分鐘，和編譯同時進行；報告的「各階段時間」同時列出加總與實際經過時間
- `plan` 之後的每一步都是 `if: always()`：前面失敗也會上傳截圖、錄影、log、報告。
- **最後的 `gate` 才決定 job 成敗**：setup／build／unit／UI／手勢任何一個失敗，job 就是紅的（以前 UI 測試 `continue-on-error` 讓失敗看起來是成功，已經拿掉）。視覺有差異、flaky 只出警告，不擋。
- 單元測試不重試；UI／手勢用 `-retry-tests-on-failure -test-iterations 2`，重試才過的標成 **flaky**（報告另外列，不算「完整驗證」）。
- 環境錯誤（模擬器開不起來、runner 斷線、測試 runner 沒啟動、一個測試都沒跑）會重開模擬器重跑該輪一次；還是不行就標成 `environment`。

## 分流規則（`plan.py`）

等級由小到大：`smoke` < `targeted` < `ui` < `animation` < `full` < `release`。

| 改動 | 等級 | 跑什麼 |
|---|---|---|
| 只改 App 資料夾裡的文件（`docs_globs`） | smoke | 單元測試＋冒煙 UI 測試（不跑視覺、手勢） |
| 一般程式（Core、模型） | smoke／targeted | 單元測試＋冒煙 UI 測試＋受影響功能的 UI 測試 |
| 改到某個功能畫面（`ui_globs`） | ui | ＋那個功能的 UI 測試、深色變體（只在有截圖的測試）、視覺比對 |
| 改到動畫／手勢（diff 裡有 `withAnimation`、`matchedGeometryEffect`、`glassEffect`、`gesture`、`sheet`… ） | animation | ＋手勢測試＋錄影 |
| commit 訊息是修正（fix、修正、修復…） | targeted | ＋改到的測試方法（從 diff 找出是哪幾個 `func test…`） |
| 共用元件（`expand_globs`：App、DesignSystem、Core、project.yml…） | full（有 UI）或 targeted | 所有 UI 測試 |
| 大版本（`MARKETING_VERSION` 前兩碼變了） | full | 全部 |
| push 到 main 且版本變了 | release | 全部＋所有變體（含特大字） |
| 改到測試框架本身 | animation 以上 | 確保框架改動有被實際跑過 |
| 手動觸發（workflow_dispatch） | 預設 full | 可選等級或直接指定 `tests` |
| 看不懂的路徑 | 往大的方向（不會略過） | |

報告的「分流」欄會列出為什麼選這個等級。

## 看結果（給 Claude Code 等 AI）

每次 run 會產生：

| Artifact | 內容 | 保留 |
|---|---|---|
| `ios-test-<app>-report` | `report.json`、`report.md`、重點圖片 | 30 天 |
| `ios-test-<app>-screens` | 全部截圖＋元素樹＋`meta.json`（也是下一次比較的 Before） | 60 天 |
| `ios-test-<app>-visual` | Before/After/Diff 拼圖、gallery、`visual.json` | 14 天 |
| `ios-test-<app>-videos` | 錄影（h264 mp4）、章節、影格拼圖 | 14 天 |
| `ios-test-<app>-logs` | xcodebuild log、模擬器設定、`env.json`、各階段狀態 | 14 天 |

另外報告會發佈到 release **`ios-test-reports`**（`<app>-latest.json/.md`、`<app>-history.json` 最近 60 次、`<app>-main.json` main 最新一次），不會過期。

在沙盒裡：

```bash
# 最新一次（可加 --branch）或指定 run；--with-visual 連視覺圖一起抓，--all 全部 artifact
python3 .github/ios-test/scripts/ios_test.py fetch --app aihub --run <run_id> --with-visual
```

它會印出 `report.md` 和圖片路徑，用 Read 工具直接看圖。

## AI 修正循環

1. commit＋push → 對應 App 的 workflow 自動跑（或手動 workflow_dispatch）
2. 用 `gh api repos/Eason3436/toolbox/actions/runs/<id>/jobs` 看進度，完成後 `fetch`
3. 讀 `report.json` 的 `verdict` 和 `failures[]`：每個失敗有 `category`
   - `code`：程式或測試真的錯了 → 看失敗截圖（`zz-failed-*`）和元素樹修程式，再 push
   - `flaky`：重試才過 → 找不穩的原因（等待條件、動畫時間），不要只是加重試
   - `environment`：runner／模擬器問題 → 手動重跑一次；連續兩次就記錄在任務、不要硬修
4. 同一個問題最多修 3 輪；還不行就把現況寫進 AI Hub 任務 checkpoint、交給使用者決定
5. **不准**：刪測試、降低門檻、加 `continue-on-error`、把有問題的截圖設成基準、把 simulator 結果說成實機結果

## 視覺回歸

- **Before 從哪來**（依序）：
  1. 手動指定的 `before_run`
  2. 核准基準：release `ios-visual-baseline` 的 `<app>.zip`（只有使用者手動跑 `ios-test.yml` 填 `promote_run` 才會更新）
  3. main 上一次 run 的 `ios-test-<app>-screens`
  4. 同分支上一個不同 commit 的 run
  
  第 3、4 種是「上一版」不是「核准過的」，報告會註明；只用 push 觸發的 run（手動觸發可能用 `app_ref` 換過程式碼，要比就用 `before_run` 指定），沒有截圖的 run 會跳過。機型、runtime、語系不同就不比（報告寫「不可比較」）。
- **AI 不能自己把截圖設成基準**；`promote` 只在使用者手動觸發的 workflow 裡執行。
- 比對內容：
  - 像素：通道差 > 24 才算、容許 ±2px 位移（Liquid Glass 的次像素抖動）、狀態列遮掉、OCR 找到的時間／日期文字遮掉（`dynamic_text_patterns`）
  - 元素：每個元素的位置（±2pt）、大小、文字變化、新增／消失
  - OCR：文字增減、字高變化 >15%（字級）、文字顏色
  - 排版檢查（只看 After）：截斷（畫面上出現「…」但元素 label 是完整的）、元素重疊、超出螢幕、壓到動態島／狀態列／Home 指示條（只看不會捲動的元素）、鍵盤蓋住輸入框
- 狀態：`unchanged`、`changed`、`glass_only`（差異都在分頁列／工具列裡、列上每個元素的文字／值／選取狀態都沒變，多半是 Liquid Glass 取樣背景不同；只認大小像「列」的元素，SwiftUI 回報成整個螢幕的 toolbar 不算）、`new`、`missing`、`size_mismatch`
- 視覺有變化不會讓 job 失敗，但報告的「完整驗證」會是否，要人（或 AI 看圖後）判斷是預期的改動還是退步。

## 手勢與動畫

- 手勢測試類別的截圖名稱用 `g-` 開頭，整輪會錄影（`simctl io recordVideo`）
- 測試裡呼叫 `ToolboxUITestKit.mark("拖動開始")`，報告會把標記對應到影片時間，並在影格拼圖上標出來
- 模擬器的動畫幀率、手勢速度和實機不同：錄影只能看「動畫有沒有走完、停在哪、會不會卡住或跳位」，**不能**拿來判斷流暢度

## 接入一個新 App

1. **在 App 資料夾放 `ios-test.json`**（照 `AIHub/ios-test.json`）：

   ```jsonc
   {
     "app": "recap",                     // workflow 和 artifact 名稱用
     "name": "Recap",
     "dir": "Recap",
     "project": "Recap.xcodeproj",
     "scheme": "Recap",
     "xcodegen": true,
     "version": { "file": "Recap/project.yml", "key": "MARKETING_VERSION" },
     "paths": ["Recap/**", ".github/workflows/recap.yml"],
     "test_globs": ["Recap/Tests/**"],
     "ui_test_globs": ["Recap/UITests/**"],
     "ui_test_target": "RecapUITests",
     "ui_globs": ["Recap/Recap/Views/**"],        // 改到這些算 UI 改動
     "expand_globs": ["Recap/Recap/Views/Theme.swift", "Recap/project.yml"],  // 共用元件
     "unit_tests": ["RecapTests"],
     "ui_tests": ["RecapUITests/RecapUITests"],
     "gesture_tests": ["RecapUITests/RecapGestureUITests"],
     "smoke_tests": ["RecapUITests/RecapUITests/testTabs"],
     "visual_tests": ["RecapUITests/RecapUITests/testTabs"],
     "variants": [{ "name": "light", "appearance": "light" }, { "name": "dark", "appearance": "dark" }],
     "features": {
       "today": { "paths": ["Recap/Recap/Views/Today*"], "ui_tests": ["RecapUITests/RecapUITests/testToday"], "screens": ["today"] }
     },
     "needs_real_device": ["麥克風錄音", "背景錄音"]
   }
   ```

2. **UI 測試 target 加上共用的 Swift 檔**（`project.yml`）：

   ```yaml
   RecapUITests:
     sources:
       - RecapUITests
       - path: ../.github/ios-test/swift
         group: ToolboxUITestKit
   ```

   截圖時呼叫 `ToolboxUITestKit.capture("today")`（或自己 `XCUIScreen.main.screenshot()` 後 `ToolboxUITestKit.save(shot, name:)`），`tearDown` 裡呼叫 `ToolboxUITestKit.saveFailure(testName: name)`。

3. **截圖前的捲動用 `ToolboxUITestKit.scroll(app, dy:)`／`scroll(app, until:)`**：`swipeUp()` 有慣性，每次停的位置不同，視覺比對會整頁都算變化（AI Hub 的「設定（更多）」實測差了約 31pt）。只用來找元素、不截圖的捲動可以照用 swipe。

4. **App 用虛構、固定的測試資料**：用 launch argument（例如 `-uitest-fixtures`）讓 App 讀 `#if DEBUG` 裡的假資料，不連網路、不登入真帳號。測試資料的時間最好用固定的時鐘：時間文字會被 OCR 遮罩（`dynamic_text_patterns`），但依現在時間改變的狀態（例如快到期變紅）遮不掉，每次跑的時間不同就會被當成畫面變化。**真實記憶、課表、個人資料、API Key 不能出現在截圖、錄影、log。**

5. **在 App 的 workflow 換成共用 job**（保留原本的 build／發佈 job，不動 IPA 流程）：

   ```yaml
   permissions:
     contents: write
     actions: read
   jobs:
     build: ...            # 原本的 job，不動
     tests:
       needs: build        # 不要跟 build 同時排隊（見下面「費用與時間」）
       if: ${{ !cancelled() }}
       uses: ./.github/workflows/ios-test-app.yml
       with:
         app: recap
       secrets: inherit
   ```

6. 第一次跑完後，請使用者看過截圖再決定要不要用 `ios-test.yml` 的 `promote_run` 核准成基準。

## 手動觸發

- 單一 App：在該 App 的 workflow（例如 AIHub）按 Run workflow，可填 `level`、`tests`（逗號分隔，`AIHubUITests/AIHubUITests/testFiveTabs`）、`before_run`（拿哪一次 run 當 Before）、`app_ref`＋`app_paths`（拿別的 commit 的 App 程式碼跑，用來比較兩個版本的畫面，測試框架仍用目前分支）
- 全部 App：`ios-test.yml`，`app` 填 `all`
- 核准基準：`ios-test.yml`，`app` 填 App 名稱、`promote_run` 填 run id

注意：workflow_dispatch 只看預設分支（main）上有的 workflow；新的 workflow 合進 main 之前只能用 push 觸發或在 main 已有的 workflow 上選分支。

## 費用與時間

- repo 是公開的，GitHub 標準 runner（含 macOS）免費；不使用付費服務
- AI Hub 在舊流程一次約 47 分鐘（UI 測試串行、每次重新編譯）。新流程 build-for-testing 一次，各輪 test-without-building 共用；小改動只跑 smoke／targeted
- 報告的「各階段時間」記錄每一步實際花多久
- **macOS job 不要同時排隊**：`xcode-27` runner 同時排兩個以上的 job 時，常常有一個等很久後被取消（「The job was not acquired by Runner」，2026-12-14 九次 run 裡四次）。所以 App workflow 的 tests 用 `needs: build` 排在 build 後面（多花 build 那 2–3 分鐘，換來不用整個重跑），手動觸發也一次一個；中央 `ios-test.yml` 在同一次 push 改到 App 資料夾時會略過那個 App，不重複跑

## 報告格式（`report.json`）

```
schema: toolbox-ios-test-report/v1
app {key, name, version}
git {sha, branch, before, app_ref}
run {id, url, attempt, event}
plan {level, reasons[], tests{unit, ui, gesture}, variants[]}
environment {requested{…device.json}, device{name, runtime, runtime_matches_preferred, runtime_difference}, host{macOS, Xcode}, probe{App 內看到的 locale／timeZone／screen}}
stages {名稱: 秒數}
results {setup, build, unit, ui{variant: …}, gesture, visual, media}
verdict {setup_ok, build_ok, unit_ok, ui_ok, gesture_ok, visual_ok, visual_status, flaky_tests[], full_verification, summary}
failures [{stage, test, category, message, screenshot, tree}]
artifacts [{name, url, expires_at, contents}]
needs_real_device [] / simulator_disclaimer / open_issues []
aihub {dedupe_key, test_results[], resources[], open_issues[], suggested_tasks[]}
```

`verdict` 分開回答：**編譯成功**、**單元測試成功**、**UI 測試成功**、**完整驗證**（前面全過＋視覺沒有未判讀的差異＋沒有 flaky）。

## AI Hub

- CI 沒有 AI Hub 憑證，也不該有（repo 公開）。CI 只產生報告；報告的 `aihub` 區塊是給 AI 用的摘要。
- Claude Code（或其他有權限的 AI）讀完報告後，用自己的 MCP 連線：
  - `list_tasks` 找 `ai-hub:collab:ios:<app>:automated-tests`，沒有才 `create_task`；`claim_task` 後 `update_task` 寫 checkpoint（摘要、測試結果、報告連結、未解決問題，**不貼原始 log**）
  - 每個 `code` 類失敗可建 `ai-hub:collab:ios:<app>:uitest-<測試名>` 任務（`suggested_tasks`）
  - `register_artifact` 登記報告 release 連結
- 想讓 AI Hub 自己顯示「各 App 最新測試狀態」，需要 AI Hub 後端加一個能力（建議）：`record_test_report`（輸入：app、commit、verdict、計數、報告 URL；存成唯讀的狀態列，不進記憶），或允許 `sync_document` 收報告 Markdown。這要能改 AI Hub 後端的 AI 做，這裡不繞過授權。
