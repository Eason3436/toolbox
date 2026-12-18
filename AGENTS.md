# AGENTS.md

所有 AI（Claude Code、Codex、Antigravity／Gemini 等）共用的開發規範。**這份是唯一的主要來源**：`CLAUDE.md`、`GEMINI.md` 只引用它再加該工具的補充，不另寫一套。改規則就改這份。

使用者寫繁體中文，回覆也用繁體中文（台灣用語、全形標點）。

## 這個 repo

`Eason3436/toolbox` 是使用者自用的 iOS App 合集：SwiftUI 寫、XcodeGen 產生專案、GitHub Actions 編譯成未簽名 IPA 發佈到 GitHub Releases，再用 **SideStore** 側載，不上架。

**這個 repo 是公開的**，不能放的東西見「公開 repo 與權限」。專案背景、身分規則、設計畫布連結在 AI Hub 記憶 `project.toolbox_repo`，不寫在 repo。

### 文件地圖

| 要知道什麼 | 讀這裡 |
|---|---|
| App 的現況、使用者的決定、檔案位置 | `docs/apps/<app>.md`（**改 App 前一定要讀**）、各 App 資料夾的 `README.md` |
| 整體架構、資料位置、App 之間共用什麼 | `docs/architecture.md` |
| 介面規範（HIG、配色檔、元件） | `docs/design-system.md` |
| 資料格式、後端 API、App 之間的契約 | `docs/api-contracts.md` |
| 重大決定與原因 | `docs/adr/` |
| 品質檢查指令、規則、例外寫法 | `docs/quality/README.md` |
| 技術債清單、審計基準 | `docs/quality/tech-debt.md`、`docs/quality/baseline.md` |
| PR 審查清單 | `docs/quality/review-checklist.md` |
| Agent Skills 的來源、授權、審查 | `.agents/README.md` |

### App 一覽

所有 App 都在 `main`，各在自己的資料夾。Workflow 是 `.github/workflows/` 裡跟說明檔同名的 `.yml`（Toolbox 是 `build.yml`）。

| App | 原始碼 | 說明（`docs/apps/`） | Release tag／檔案 |
|---|---|---|---|
| Toolbox 工具箱 | `Toolbox/`、`Packages/FootprintCore/`、根目錄 `project.yml` | `toolbox.md` | `latest`／`Toolbox.ipa` |
| Screenshots 截圖腦 | `Screenshots/` | `screenshots.md` | `screenshots-latest`／`Screenshots.ipa` |
| Recap | `Recap/` | `recap.md` | `recap-latest`／`Recap.ipa` |
| Ledger 記帳 | `Ledger/` | `ledger.md` | `ledger-latest`／`Ledger.ipa` |
| Ledger 磁力特別版 | `LedgerMagnet/` | `ledger-magnet.md` | `ledger-magnet-latest`／`LedgerMagnet.ipa` |
| LiveContainer 捷徑版 | `LiveContainer/`（overlay＋patches） | `livecontainer.md` | `livecontainer-latest`／`LiveContainer.ipa`、`LiveContainer+SideStore.ipa` |
| EnRecall 背單字（主畫面名稱 Lexi） | `EnRecall/` | `enrecall.md` | `enrecall-latest`／`EnRecall.ipa` |
| Sweep 相簿清理 | `Sweep/` | `sweep.md` | `sweep-latest`／`Sweep.ipa` |
| DrivePlayer 雲端播放器 | `DrivePlayer/` | `driveplayer.md` | `driveplayer-latest`／`DrivePlayer.ipa` |
| Atmos 台灣天氣 | `Atmos/` | `atmos.md` | `atmos-latest`／`Atmos.ipa` |
| AI Hub | `AIHub/` | `aihub.md` | `aihub-latest`／`AIHub.ipa` |
| HealthMi（第三方） | 無，CI 直接 clone 上游 | `healthmi.md` | `healthmi-latest`／`HealthMi.ipa` |

下載網址格式見「給使用者 IPA 的規則」。tag 每次建置都刪掉重建（永遠放最新版），release 標題寫是哪個 commit。

## 開發流程（每個 AI 都一樣）

1. **認領**：照「AI Hub 協作」找或建任務，`claim_task` 後才動手。
2. **讀說明**：`docs/apps/<app>.md`，跨 App 再讀 `docs/architecture.md`、`docs/api-contracts.md`。
3. **先搜尋現有實作**（下一節，必做）。
4. **讀 Skills**：碰到介面或 Swift 程式先讀對應的 Skill（見「Agent Skills」）。
5. **小範圍修改**：照「修改原則」。
6. **本機檢查**：`python3 scripts/quality/quality.py check`；純 Swift 套件在 Linux 也能跑 `swift test`（見 `docs/quality/README.md`）。
7. **更新文件**：`docs/apps/<app>.md` 的現況、更新日誌＋`MARKETING_VERSION`；新的重大決定寫 ADR；不修的問題寫進 `docs/quality/tech-debt.md`。
8. **分支與 PR**：從 `main` 開分支，改完開 PR 合回 `main`，照 `.github/pull_request_template.md` 填。CI 的 `quality.yml` 會再檢查；App 能不能編譯看各 App 的 workflow。
9. **收工**：照「AI Hub 協作」第 6 步。

舊分支（`ui-check`、`claude/project-thread-*`、合併前各 App 的分支）都不要再用。

## 動手前先搜尋現有實作（必做）

新增型別、函式、服務、畫面元件、腳本、workflow 或文件前：

1. 用 `git grep -n "<關鍵字>"` 搜**整個 repo**（型別名、API 名、畫面上的字、UserDefaults／鑰匙圈的鍵），不只自己的 App；再看 `docs/apps/<app>.md` 和 `docs/architecture.md` 的「已經有的實作」。
2. 同一個 App 已經有：直接用或擴充，不另寫一份。
3. 別的 App 有一樣的東西：各 App 是獨立專案、沒有共用模組，照同樣的模式和命名做，不要為了共用新建跨 App 套件（要建先寫 ADR、問使用者）。規範要求「原封不動複製」的檔案照規則同步（見 `docs/architecture.md`）。
4. PR 說明寫「搜尋了什麼、為什麼沒有重用」。

## 修改原則

- **先找根本原因再修**，不疊加暫時的補丁（加延遲、重試、特例判斷把症狀蓋掉）。真的需要暫時解法時，在程式註解和 `docs/quality/tech-debt.md` 寫原因和什麼時候拿掉。
- **不過度工程化**：沒有第二個使用的地方前，不抽 protocol、泛型、設定開關或跨 App 套件；不為「將來可能」先寫。
- 只改任務範圍內的東西。範圍外的問題列給使用者或寫進 tech-debt，不順手重構；不為品質指標大量拆檔、改名或重寫正常運作的程式。
- 改資料格式（SwiftData 模型、JSON、UserDefaults 鍵、鑰匙圈鍵、App Group 檔案、後端欄位）要能讀舊資料，契約見 `docs/api-contracts.md`。
- 刪除或無法復原的操作要先問使用者。

## 品質檢查

```sh
python3 scripts/quality/quality.py check [--base origin/main]  # 只看新增或修改的行
python3 scripts/quality/quality.py tools   # 看哪些外部工具有裝
python3 scripts/quality/quality.py audit   # 全 repo 審計，跟 docs/quality/baseline.json 比
python3 -m unittest discover -s scripts/quality/tests
```

- **只擋新的技術債**：舊程式的問題記在 `docs/quality/baseline.md`、`tech-debt.md`，不會讓 CI 失敗。錯誤（error）讓 CI 失敗；警告（warning）出現在 PR 上，要嘛修、要嘛在 PR 說明寫原因。
- 主要規則：非測試程式不准 `try!`、隱式解包 `!` 型別；SwiftData 要給 `url:`；`LCLiveActivityAttributes.swift`／`LCWidgetSnapshot.swift` 的副本要一模一樣；不准提交 `.xcodeproj`、`Secrets.xcconfig`、IPA；機密（gitleaks）；新第三方套件要有 ADR；新 workflow 要寫 `permissions`、第三方 action 釘 commit SHA、不准 `pull_request_target`。完整規則表在 `docs/quality/README.md`。
- 確定要例外時，在同一行或上一行寫 `quality-ignore: <規則代號> <原因>`（原因必填，範例見 `docs/quality/README.md`）；機密、`Secrets.xcconfig`、副本同步、workflow 安全等規則不能略過（清單見 `docs/quality/README.md`）。
- 外部工具（swift-format、jscpd、gitleaks、actionlint、zizmor、ruff）本機沒裝時跳過並提示；CI 用 `--require-tools`，少一個或跑失敗都是錯誤。

## Agent Skills（專案層級）

Skill 原始檔只有一份，在 `.agents/skills/`（Codex、Antigravity 原生讀；Claude Code 經 `.claude/skills/` 的符號連結讀）。來源、授權、審查紀錄、更新方法見 `.agents/README.md`。

| Skill | 檔案 | 什麼時候**一定要先讀** |
|---|---|---|
| `apple-design` | `.agents/skills/apple-design/SKILL.md` | 新增或修改任何原生 App 的介面（畫面、元件、導覽、版面、配色、字體、圖示、動畫、觸覺回饋、深色模式、Liquid Glass、Widget、Live Activity、App Intents／Siri）；介面審查、設計稿或截圖評論 |
| `swiftui-pro` | `.agents/skills/swiftui-pro/SKILL.md` | 撰寫、修改或審查 Swift／SwiftUI 程式（含修 bug、新功能） |
| `de-ai-ui` | `.agents/skills/de-ai-ui/SKILL.md` | 使用者說介面廉價、塑膠感、AI 感、要「去 AI 味」、要更精緻；做網頁、HTML artifact、Figma 稿 |
| `impeccable` | `.agents/skills/impeccable/SKILL.md` | 設計審查（`critique`、`audit`）、改善既有介面與無障礙，以網頁、HTML artifact 為主；原生 App 只當補充（見「衝突時怎麼辦」） |

讀法：

1. 任務碰到上表的情況，**動手前**先完整讀那個 SKILL.md，再照它的說明只載入需要的參考檔（不要整個資料夾讀進來）。碰到好幾種就都讀，例如改 SwiftUI 畫面＝`apple-design`＋`swiftui-pro`。
2. 回覆時用一句話說這次讀了哪些 Skill。
3. Skill 的建議是**檢查標準，不是改程式的授權**：只改任務範圍內的；範圍外的問題（例如舊 API）列給使用者決定，不順手改。

### 規範的優先順序（衝突時上面的贏）

1. **使用者這次明確的要求，以及這份文件和 `docs/apps/` 記錄的限制與使用者決定**（SideStore 免費帳號、不加第三方套件、各 App 的 Swift 語言模式與最低 iOS、Bundle ID、資料位置、選定的介面如配色主題與分頁列樣式），Skill 不能推翻。使用者的要求違反 HIG 時照做，但先說明違反哪一條、代價是什麼。
2. **Apple Human Interface Guidelines（HIG）**：所有原生 App（含 Widget、Live Activity、App Intents 介面）**最高的設計規範**，任何 Skill、個人偏好或「看起來比較好看」都不能蓋過。
3. `apple-design`：套用 HIG 的審查與改善方法（五個檢查面向、嚴重度、引用格式）。
4. `swiftui-pro`：Swift／SwiftUI 程式的正確性、現代 API、效能、無障礙。
5. `de-ai-ui`、`impeccable`：以網頁為主。對原生 App **只用不違反 HIG 的部分**；網頁、HTML artifact 才能完整套用。

### HIG 原文

`apple-design` 沒附 HIG 原文（不在 MIT 授權內，repo 又公開）。要引用或確認最新內容讀 `https://developer.apple.com/design/human-interface-guidelines/<頁面>`（如 `buttons`，對照表在 `apple-design/SKILL.md`）；不能連網就標明沒對照原文。引用格式「頁面 › 標題」，原文引述每段少於 15 字。

### 衝突時怎麼辦

**de-ai-ui、impeccable 用在原生 App 時**：

- 字型：系統字型（SF Pro，中文自動用蘋方-繁）和 Dynamic Type 文字樣式（`.body`、`.headline`…），**不要**指定 Inter、Plus Jakarta Sans、MiSans、PingFang SC 等。
- 數字對齊：`tabular-nums` 在 SwiftUI 是 `.monospacedDigit()`。
- 圖示：SF Symbols，**不要**換成 Lucide、Phosphor、Tabler（Ledger 已 vendor 的 PulsoIcon 照原樣）。
- 間距、圓角：系統元件的預設間距與同心圓角，不硬套 8px 栅格與圓角階梯。
- 顏色：語意色或各 App 的配色檔（`docs/design-system.md`），不要整個改成純灰。
- 材質：Liquid Glass 只放控制層（HIG），不因「去玻璃擬態」拿掉。
- 文案：de-ai-ui 詞庫是簡體中文；概念照用（去空話、驚嘆號、裝飾 Emoji），一律寫繁體中文、台灣用語。

**impeccable**：

- 跟 `de-ai-ui` 不重複跑：做新網頁、HTML artifact、Figma 稿或說「去 AI 味」用 `de-ai-ui`；審查、改善既有介面、無障礙用 `impeccable`。
- 原生 App 用它的原生版（平台設 `ios`），衝突以 HIG、`apple-design`、`swiftui-pro` 為準；detector、`live`、`generate` 只用於網頁。
- 不跑 `npx impeccable install`／`update`、`hooks on`（全域安裝、改設定）；telemetry 由使用者決定。
- 設計規範以 `docs/design-system.md` 為準，不另建 DESIGN.md；`init` 寫 PRODUCT.md 進 repo 前先問使用者。

**apple-design**：

- 它說「不要在 App 裡放外觀切換」，但 Recap、EnRecall、Ledger 的配色主題是使用者要的功能，**不要移除**，審查時最多提建議。
- `pt-br-copy.md`（巴西葡萄牙文）、`web-build.md`（做網頁）跟原生 App 無關，不用讀。

**swiftui-pro**：

- 它預設 iOS 27、Swift 6.4。**不要**為它改任何 App 的最低 iOS 或 Swift 語言模式（例如 Recap 刻意用 Swift 5）；新 API 看該 App 的 deployment target 或加 `#available`（也是 swiftui-pro 的規則）。
- 「一個型別一個檔案」只用在新程式，不為此重構既有檔案。
- 「避免 UIKit」：既有的 UIKit 橋接（例如 Ledger 的 `SaveWave`）是刻意的，不要改。「不要加第三方套件」跟專案規則一致。

### 新增 Skill

步驟見 `.agents/README.md`：放進 `.agents/skills/<名稱>/`、在 `.claude/skills/` 建符號連結、觸發時機加進上表。不全域安裝、不在 `.claude/skills/` 放第二份、不改上游檔案。

## 建置與發佈

- 專案檔用 **XcodeGen**（各 App 資料夾的 `project.yml`），不提交 `.xcodeproj`
- **沙盒沒有 Xcode，CI 就是 App 的編譯器**（Linux 版 Swift 只能跑純 Swift 套件的測試）。push 後看 Actions 結果，失敗就讀 build log 修
- Runner：Toolbox、LiveContainer 用 `macos-26`（Toolbox 自動挑最新的 Xcode），其他 App 都用 `xcode-27`（iOS 27 SDK）
- 觸發：
  - `build.yml`（Toolbox）只忽略其他 App 的資料夾（`Screenshots/`、`Ledger/`、`LedgerMagnet/`、`EnRecall/`、`Sweep/`、`DrivePlayer/`、`Atmos/`、`AIHub/`）和它們的 workflow，其他改動**每個分支每次 push 都跑**；只有 push 到 `main` 才更新 `latest` release
  - 其他 App 的 workflow（recap、ledger、ledger-magnet、enrecall、sweep、driveplayer、atmos、aihub）：push 改到自己的資料夾時跑，也可手動；`recap.yml` 另在改到 `Recap/` 的 PR 跑（不發佈）。`aihub.yml` 只有 main 發佈 `aihub-latest`（2026-12-14 起；分支建置曾蓋回舊版），分支 IPA 在 artifact `AIHub-ipa`。**其餘 App 任何分支 push 都會更新 `*-latest`**（技術債，見 `tech-debt.md`），在分支改它們 push 就會發佈
  - `screenshots.yml`：只能手動
  - `livecontainer.yml`、`healthmi.yml`：改到 workflow 本身（或 `LiveContainer/`）時跑，也可手動並指定上游 ref
  - `quality.yml`：每個 PR、每次 push 跑品質檢查，每週一跑全 repo 審計；只讀權限、不發佈、不用 secrets
  - push 事件偶爾沒觸發就用 workflow_dispatch 手動跑；macOS job 偶爾拿不到 runner 被取消，重跑即可
- Recap、Screenshots、Ledger、EnRecall、Sweep、AI Hub 的 workflow 在模擬器跑單元測試（AI Hub 另跑 UI 測試，截圖在 artifact `aihub-screenshots`）；純 Swift 套件（FootprintCore、DrivePlayer Core、AtmosCore、HubKit）在 ubuntu 跑 `swift test`
- 發佈用的 workflow（各 App 的 `*.yml`）是正式部署流程：改之前先問使用者並寫 ADR

### 給使用者 IPA 的規則

每次編譯完，**一律附 GitHub Releases 下載連結**：
`https://github.com/Eason3436/toolbox/releases/download/<tag>/<檔名>.ipa`（tag 與檔名見「App 一覽」），並說明目前是哪個 commit／版本。

## 限制與慣例

- **SideStore 免費 Apple ID**：同時最多 3 個 App、每 7 天 10 個 App ID（每個 extension 也算）、7 天要重簽，新增 extension 前要想清楚
- SideStore 不接受非 ASCII 的 App 名稱，`CFBundleName`／`CFBundleDisplayName` 用英文（Toolbox，不是工具箱）
- 不能用 CloudKit、HealthKit 等需要付費帳號的權限
- **SwiftData 不用預設的 `default.store`**（`.modelContainer(for:)`、`ModelContainer(for:)`、沒給 url 的 `ModelConfiguration`）：它在 App Group 裡，LiveContainer 中所有 App 共用一個檔案，輪流打開會互相遷移掉資料表（ADR 0006）。一律用 `ModelConfiguration(schema:url:)` 指到 App 自己 Application Support 裡有 App 名稱的檔案（見 `EnRecall/EnRecall/App/AppDatabase.swift`）
- **使用者不付費 API**（包括 Claude API），可以用 Apple 裝置端模型（Foundation Models）、Gemini 和 Groq 的免費額度。例外：EnRecall 的助理（使用者 2026-11-23 要求改用 Claude API）、Recap 的 Claude 供應者（1.2.0，用使用者在 App 輸入的 Key）
- 盡量用 Apple 原生框架，不加第三方套件（例外先問使用者並寫 ADR，例如 PulsoIcon）
- App 圖示用 Icon Composer 格式（`AppIcon.icon`，Liquid Glass）
- 使用者喜歡 Apple 原生、HIG 風格的介面，不要「AI 感」。**HIG 是原生 App 的最高設計規範**；動介面前先讀 `apple-design`，規範整理在 `docs/design-system.md`
- 動畫要有目的（回饋、引導、維持空間脈絡）、短、可以中斷（用 SwiftUI 的 spring／`withAnimation`，不用固定延遲串動畫）
- 方向用 leading／trailing，不用 left／right；有方向性的圖示（返回、播放進度、箭頭）要能在 RTL 語系鏡像。數字、金額、日期與時間軸用 `formatted()`／`FormatStyle` 依語系處理，不手動拼字串
- 觸覺回饋用系統的 `sensoryFeedback`／`UIFeedbackGenerator`，跟視覺事件同步，不過度使用
- Bundle ID 前綴 `com.eason3436.`（指定的例外，不要改：DrivePlayer `com.yueze.driveplayer`、Atmos `com.void.atmos`、LiveContainer 跟官方一樣 `com.kdt.livecontainer`）
- 改 Swift 語言模式、最低 iOS 版本、Bundle ID 或新增 extension 都要使用者同意

## 公開 repo 與權限

- 金鑰、密碼、token、專案 ref、後端網址、個人資料（姓名、帳號歸屬、家人、學校等）都**不能進 repo**，包括 commit 訊息、PR 內文、release 說明、測試資料。網址與金鑰只放 App 內設定＋鑰匙圈或 Actions Secrets（CI 寫成 gitignore 的 `Config/Secrets.xcconfig`），`quality.py check` 用 gitleaks 擋
- 不改 GitHub 帳號、repo 設定、分支保護、協作者權限、Actions Secrets，只動這個 repo
- 不改正式部署（Supabase 專案、Edge Function、資料表、排程、Auth 設定），需要時建 AI Hub 任務交給有權限的 AI，寫清楚到不用再問
- 使用者既有的 EnRecall Supabase 專案（網頁／Android 版的資料）**絕對不能改、刪、寫入，也不要再讀**
- 不破壞既有 API、MCP 工具、使用者資料（SwiftData store、App Group 檔案、鑰匙圈、UserDefaults 鍵）

## AI Hub 協作

使用者會切換不同 AI，大家透過 **AI Hub（MCP 伺服器 `AI_Hub_V2`）** 共用記憶與任務，它是唯一權威來源。Notion「AI記憶庫」已停用：不讀、不寫、不刪。

有 AI Hub 工具時：

1. **開工**：`heartbeat` → `search_memory` 讀 `project.toolbox_repo`（身分規則、專案背景）、`project.toolbox_repo.workflow`（完整流程）、`rules.*`、`profile.*`、要改的 App 的 `project.<app>`。記憶是摘要，版本、合併狀態以 repo 為準。
2. **找任務**：`list_tasks`。有同一件事的任務就讀它的 checkpoint 接著做；`assigned_agent`＋`lease_until` 沒過期代表別的 AI 正在做，不要搶。沒有才 `create_task`。
3. **認領**：`claim_task` 拿 20 分鐘租約，之後每次更新帶最新的 `lease_token`＋`revision`；revision 衝突就重讀再做，租約過期重新認領。
4. **工作中**：使用者改偏好或規則、功能完成、commit／push、CI 結果、發現 bug 或限制、技術決策時 `update_task`。status 只收 `running`、`waiting`（等使用者處理，不是交接用）、`completed`。checkpoint **整份取代**，每次都帶上之前的內容。要長期保存的變更也更新 `project.<app>` 記憶。
5. **登記成果**：PR、release、發佈的檔案用 `register_artifact` 登記在任務上。
6. **收工**：一定再更新 checkpoint；做完設 `completed`；要別的 AI 接手用 `handoff_task`，寫清楚到不用再問。

dedupe_key（同一件事永遠同一個 key，不用日期、AI 名稱、隨機值）：

- App 開發：`ai-hub:collab:ios:<app>:<主題>`，`<app>`：toolbox／screenshots／recap／ledger／ledger-magnet／livecontainer／lexi／sweep／driveplayer／atmos／aihub／healthmi
- 跨 App、設定、治理：`ai-hub:collab:claude-code:<主題>`（沿用既有命名，任何 AI 都用這個）

checkpoint 欄位：category（`ios-app`）、summary、updated_at_taipei（`YYYY-MM-DD HH:mm`）、agent、app、version、branch、commit、completed_steps、test_results、decisions、open_issues、resources（title＋url）、next_steps。

沒有 AI Hub 工具或連不上時：不另建平行的記憶系統，照這份文件繼續做，在回覆最後列出「未同步到 AI Hub」的完整內容（上面的 checkpoint 欄位）讓人補寫。沒拿到成功的工具回應前，不能說「已同步」。

API 金鑰、密碼、OAuth token、驗證碼、金額、健康資料不寫進 AI Hub。

## 持續維護

- **重大決定寫 ADR**（新套件、架構、資料格式、CI、規範的改變）：`docs/adr/NNNN-<主題>.md`，格式見 `docs/adr/README.md`。被取代的 ADR 標「已取代」連到新的，不刪。
- **技術債**：不修的問題寫進 `docs/quality/tech-debt.md`（優先度、影響、建議作法），修好移到「已處理」並寫日期。
- **定期檢查**：每週一的全 repo 審計跟 `docs/quality/baseline.json` 比較，結果在 Actions 的 Summary；變差的項目開任務或寫進 tech-debt；修掉一批技術債後用 `python3 scripts/quality/quality.py audit --write` 更新基準，跟修改一起 commit。
- **文件跟程式不一致時以程式為準**，順手修文件；`quality.py check` 會標出文件裡指到不存在（含這次刪掉）的路徑。
- 這份文件要在 22,000 bytes 以下（Antigravity 單檔只讀 24,000 bytes、Codex 32 KiB；`quality.py check` 超過 22,000 警告、24,000 擋，ADR 0001）。App 的細節寫在 `docs/apps/`。
