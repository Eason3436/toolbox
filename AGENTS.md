# AGENTS.md

所有 AI（Claude Code、Codex、Antigravity／Gemini 和其他）共用的開發規範。**這份是唯一的主要來源**：`CLAUDE.md`、`GEMINI.md` 只引用這份，加上該工具自己的補充，不要在那裡另寫一套規則。改規則就改這份。

使用者寫繁體中文，回覆也用繁體中文（台灣用語、全形標點）。

## 這個 repo

`Eason3436/toolbox` 是使用者自用的 iOS App 合集：全部用 SwiftUI 寫，XcodeGen 產生專案，GitHub Actions 編譯成未簽名 IPA、發佈到 GitHub Releases，再用 **SideStore** 側載。不上架。

**這個 repo 是公開的**，不能放的東西見「公開 repo 與權限」。專案背景、身分規則、設計畫布連結存在 AI Hub 記憶 `project.toolbox_repo`，不寫在 repo。

### 文件地圖

| 要知道什麼 | 讀這裡 |
|---|---|
| 某個 App 的現況、使用者的決定、檔案位置 | `docs/apps/<app>.md`（**改那個 App 前一定要讀**），各 App 資料夾的 `README.md` |
| 整體架構、資料放哪裡、App 之間共用什麼 | `docs/architecture.md` |
| 介面規範（HIG、配色檔、元件） | `docs/design-system.md` |
| 資料格式、後端 API、App 之間的契約 | `docs/api-contracts.md` |
| 重大決定與原因 | `docs/adr/` |
| 品質檢查指令、規則、例外寫法 | `docs/quality/README.md` |
| 技術債清單、審計基準 | `docs/quality/tech-debt.md`、`docs/quality/baseline.md` |
| PR 審查清單 | `docs/quality/review-checklist.md` |
| Agent Skills 的來源與授權 | `.agents/README.md` |

### App 一覽

所有 App 都在 `main`，各自在自己的資料夾。

| App | 原始碼 | 說明 | Workflow | Release（下載連結） |
|---|---|---|---|---|
| Toolbox 工具箱 | `Toolbox/`、`Packages/FootprintCore/`、根目錄 `project.yml` | `docs/apps/toolbox.md` | `build.yml` | [`latest`/Toolbox.ipa](https://github.com/Eason3436/toolbox/releases/download/latest/Toolbox.ipa) |
| Screenshots 截圖腦 | `Screenshots/` | `docs/apps/screenshots.md` | `screenshots.yml` | [`screenshots-latest`/Screenshots.ipa](https://github.com/Eason3436/toolbox/releases/download/screenshots-latest/Screenshots.ipa) |
| Recap | `Recap/` | `docs/apps/recap.md` | `recap.yml` | [`recap-latest`/Recap.ipa](https://github.com/Eason3436/toolbox/releases/download/recap-latest/Recap.ipa) |
| Ledger 記帳 | `Ledger/` | `docs/apps/ledger.md` | `ledger.yml` | [`ledger-latest`/Ledger.ipa](https://github.com/Eason3436/toolbox/releases/download/ledger-latest/Ledger.ipa) |
| Ledger 磁力特別版 | `LedgerMagnet/` | `docs/apps/ledger-magnet.md` | `ledger-magnet.yml` | [`ledger-magnet-latest`/LedgerMagnet.ipa](https://github.com/Eason3436/toolbox/releases/download/ledger-magnet-latest/LedgerMagnet.ipa) |
| LiveContainer 捷徑版 | `LiveContainer/`（overlay＋patches） | `docs/apps/livecontainer.md` | `livecontainer.yml` | [`livecontainer-latest`/LiveContainer.ipa](https://github.com/Eason3436/toolbox/releases/download/livecontainer-latest/LiveContainer.ipa)（另有 `LiveContainer+SideStore.ipa`） |
| EnRecall 背單字（主畫面名稱 Lexi） | `EnRecall/` | `docs/apps/enrecall.md` | `enrecall.yml` | [`enrecall-latest`/EnRecall.ipa](https://github.com/Eason3436/toolbox/releases/download/enrecall-latest/EnRecall.ipa) |
| Sweep 相簿清理 | `Sweep/` | `docs/apps/sweep.md` | `sweep.yml` | [`sweep-latest`/Sweep.ipa](https://github.com/Eason3436/toolbox/releases/download/sweep-latest/Sweep.ipa) |
| DrivePlayer 雲端播放器 | `DrivePlayer/` | `docs/apps/driveplayer.md` | `driveplayer.yml` | [`driveplayer-latest`/DrivePlayer.ipa](https://github.com/Eason3436/toolbox/releases/download/driveplayer-latest/DrivePlayer.ipa) |
| Atmos 台灣天氣 | `Atmos/` | `docs/apps/atmos.md` | `atmos.yml` | [`atmos-latest`/Atmos.ipa](https://github.com/Eason3436/toolbox/releases/download/atmos-latest/Atmos.ipa) |
| AI Hub | `AIHub/` | `docs/apps/aihub.md` | `aihub.yml` | [`aihub-latest`/AIHub.ipa](https://github.com/Eason3436/toolbox/releases/download/aihub-latest/AIHub.ipa) |
| HealthMi（第三方） | 無，CI 直接 clone 上游 | `docs/apps/healthmi.md` | `healthmi.yml` | [`healthmi-latest`/HealthMi.ipa](https://github.com/Eason3436/toolbox/releases/download/healthmi-latest/HealthMi.ipa) |

Release 的 tag 每次建置都會被刪掉重建（同一個 tag 永遠放最新版），release 標題會寫是哪個 commit。

## 開發流程（每個 AI 都一樣）

1. **認領**：照「AI Hub 協作」找既有任務或建新任務、`claim_task` 後才動手。別的 AI 正在做（租約沒過期）就不要重做。
2. **讀說明**：`docs/apps/<app>.md`，跨 App 的改動再讀 `docs/architecture.md`、`docs/api-contracts.md`。
3. **先搜尋現有實作**（下一節，必做）。
4. **讀 Skills**：碰到介面或 Swift 程式就先讀對應的 Skill（見「Agent Skills」）。
5. **小範圍修改**：照「修改原則」。
6. **本機檢查**：`python3 scripts/quality/quality.py check`（只檢查這次新增或修改的行）；有純 Swift 套件的 App，Linux 也能跑 `swift test`（見 `docs/quality/README.md`）。
7. **更新文件**：`docs/apps/<app>.md` 的現況、更新日誌＋`MARKETING_VERSION`、新的重大決定寫 ADR、這次不修的問題寫進 `docs/quality/tech-debt.md`。
8. **分支與 PR**：從 `main` 開分支，改完開 PR 合回 `main`，照 `.github/pull_request_template.md` 填。CI 的 `quality.yml` 會再檢查一次；沙盒沒有 Xcode，App 能不能編譯看各 App 的 workflow。
9. **收工**：更新 AI Hub checkpoint；做完設 `completed`，要別人接手就 `handoff_task`。

舊分支（`ui-check`、`claude/project-thread-*`、合併前各 App 的分支）都不要再用。

## 動手前先搜尋現有實作（必做）

新增型別、函式、服務、畫面元件、腳本、workflow 或文件之前：

1. 用 `git grep -n "<關鍵字>"` 搜**整個 repo**（型別名、API 名、畫面上的字、UserDefaults／鑰匙圈的鍵），不只搜自己的 App；再看 `docs/apps/<app>.md` 和 `docs/architecture.md` 的「已經有的實作」。
2. 同一個 App 已經有：直接用或擴充，不另寫一份。
3. 別的 App 有一樣的東西：各 App 是獨立專案、沒有共用模組。照同樣的模式和命名做，不要為了共用新建跨 App 套件（要建先寫 ADR、問使用者）。規範要求「原封不動複製」的檔案照規則同步（見 `docs/architecture.md`）。
4. PR 說明寫「搜尋了什麼、為什麼沒有重用」。

## 修改原則

- **先找根本原因再修**，不疊加暫時的補丁（多加一層延遲、重試、特例判斷把症狀蓋掉）。真的需要暫時解法時，在程式註解和 `docs/quality/tech-debt.md` 寫下原因和什麼時候拿掉。
- **不過度工程化**：還沒有第二個使用的地方之前，不抽 protocol、泛型、設定開關或跨 App 套件；不為「將來可能」先寫。
- 只改任務範圍內的東西。範圍外看到的問題列給使用者或寫進 tech-debt，不順手重構；不為了品質指標大量拆檔、改名或重寫正常運作的程式。
- 改資料格式（SwiftData 模型、JSON、UserDefaults 鍵、鑰匙圈鍵、App Group 檔案、跟後端的欄位）要能讀舊資料，契約見 `docs/api-contracts.md`。
- 刪除或無法復原的操作要先問使用者。

## 品質檢查

```sh
python3 scripts/quality/quality.py check            # 跟 main 比，只看新增或修改的行
python3 scripts/quality/quality.py check --base origin/main
python3 scripts/quality/quality.py tools            # 看哪些外部工具有裝
python3 scripts/quality/quality.py audit            # 全 repo 審計，跟 docs/quality/baseline.json 比
python3 -m unittest discover -s scripts/quality/tests
```

- **只擋新的技術債**：舊程式的問題記在 `docs/quality/baseline.md`、`tech-debt.md`，不會讓 CI 失敗。錯誤（error）會讓 CI 失敗；警告（warning）出現在 PR 上，要嘛修、要嘛在 PR 說明寫原因。
- 主要規則：非測試程式不准 `try!`、隱式解包 `!` 型別；SwiftData 一定要給 `url:`；`LCLiveActivityAttributes.swift`／`LCWidgetSnapshot.swift` 的副本要一模一樣；不准提交 `.xcodeproj`、`Secrets.xcconfig`、IPA；機密（gitleaks）；新增第三方套件要有 ADR；新 workflow 要寫 `permissions`、第三方 action 釘 commit SHA、不准 `pull_request_target`。完整規則表在 `docs/quality/README.md`。
- 確定要例外時，在同一行或上一行寫 `quality-ignore: <規則代號> <原因>`（原因必填，例如 `// quality-ignore: SW301 預覽用的 in-memory container 失敗就該當掉`）。
- 外部工具（swift-format、jscpd、gitleaks、actionlint、zizmor、ruff）沒裝時會跳過並提示；CI 全部都有。

## Agent Skills（專案層級）

Skill 的原始檔只有一份，在 `.agents/skills/`（Codex、Antigravity 原生讀這裡；Claude Code 透過 `.claude/skills/` 的符號連結讀同一份）。來源、授權、審查紀錄、更新方法見 `.agents/README.md`。

| Skill | 檔案 | 什麼時候**一定要先讀** |
|---|---|---|
| `apple-design` | `.agents/skills/apple-design/SKILL.md` | 新增或修改任何 Apple 原生 App 的介面：畫面、元件、導覽、版面、配色、字體、圖示、動畫、觸覺回饋、深色模式、Liquid Glass、Widget、Live Activity、App Intents／Siri 的介面；介面審查、設計稿或截圖評論 |
| `swiftui-pro` | `.agents/skills/swiftui-pro/SKILL.md` | 撰寫、修改或審查 Swift／SwiftUI 程式（包含修 bug 和新功能，不只審查） |
| `de-ai-ui` | `.agents/skills/de-ai-ui/SKILL.md` | 使用者說介面廉價、塑膠感、AI 感、要「去 AI 味」、要更精緻；做網頁、HTML artifact、Figma 稿 |

讀法：

1. 任務碰到上表的情況，**動手前**先完整讀那個 SKILL.md，再照它的說明只載入需要的 `references/`（不要整個資料夾讀進來）。同時碰到好幾種就都讀，例如改 SwiftUI 畫面＝`apple-design`＋`swiftui-pro`。
2. 回覆時用一句話說這次讀了哪些 Skill。
3. Skill 的建議是**檢查標準，不是改程式的授權**：只改這次任務範圍內的東西；範圍外看到的問題（例如舊 API）列出來給使用者決定，不要順手改。

### 規範的優先順序（衝突時上面的贏）

1. **使用者這次明確的要求，以及這份文件和 `docs/apps/` 記錄的專案限制與使用者決定**：SideStore 免費帳號的限制、不加第三方套件、各 App 的 Swift 語言模式與最低 iOS 版本、Bundle ID、資料存放位置、使用者已經選定的介面（配色主題、分頁列樣式等）。這些是技術限制和使用者的選擇，Skill 不能推翻。使用者的明確要求如果違反 HIG，照使用者的做，但要先說明違反 HIG 的哪一條、可能的代價。
2. **Apple Human Interface Guidelines（HIG）**：所有 Apple 原生 App（這個 repo 的每個 App，以及它們的 Widget、Live Activity、App Intents 介面）**最高的設計規範**。任何 Skill、個人偏好或「看起來比較好看」都不能蓋過 HIG。
3. `apple-design`：套用 HIG 的審查與改善方法（五個檢查面向、嚴重度、引用格式）。
4. `swiftui-pro`：Swift／SwiftUI 程式的正確性、現代 API、效能、無障礙。
5. `de-ai-ui`：去 AI 味的檢查清單。對原生 App **只用不違反 HIG 的部分**；網頁、HTML artifact 才能完整套用。

### HIG 原文

`apple-design` 沒有附 Apple 的 HIG 原文（Apple 的文字不在 MIT 授權範圍，repo 又是公開的）。需要引用或確認最新內容時，到 Apple 官方頁面讀：`https://developer.apple.com/design/human-interface-guidelines/<頁面名稱>`（例如 `buttons`、`tab-bars`、`layout`；頁面名稱對照在 `apple-design/SKILL.md` 的表格）。沒辦法連網時照 SKILL.md 的說明，標明引用沒有對照原文確認。引用用「頁面 › 標題」格式，原文引述每段少於 15 個字。

### 衝突時怎麼辦

**de-ai-ui 用在原生 App 時**（它原本是為網頁寫的）：

- 字型：用系統字型（SF Pro，中文由系統自動用蘋方-繁）和 Dynamic Type 文字樣式（`.body`、`.headline`…），**不要**指定 Inter、Plus Jakarta Sans、MiSans、PingFang SC 等字型。
- 數字對齊：`tabular-nums` 在 SwiftUI 是 `.monospacedDigit()`。
- 圖示：用 SF Symbols，**不要**換成 Lucide、Phosphor、Tabler（Ledger 已 vendor 的 PulsoIcon 例外，照原樣）。
- 間距、圓角：用系統元件的預設間距與同心圓角，不要硬套 8px 栅格和它的圓角階梯。
- 顏色：用語意色，或各 App 自己的配色檔（見 `docs/design-system.md`），不要把整個 App 改成純灰。
- 材質：Liquid Glass 只放控制層，照 HIG，不要因為「去玻璃擬態」就拿掉系統的 Liquid Glass。
- 文案：它的詞庫是簡體中文；概念照用（去空話、去驚嘆號、去裝飾 Emoji），寫出來一律繁體中文、台灣用語。

**apple-design**：

- 它說「不要在 App 裡放外觀切換」。Recap、EnRecall、Ledger 的配色主題是使用者要的功能，**不要移除**；審查時最多提出建議。
- `pt-br-copy.md`（巴西葡萄牙文）、`web-build.md`（做網頁）跟原生 App 無關，不用讀。

**swiftui-pro**：

- 它預設 iOS 27、Swift 6.4。**不要**為了它改任何 App 的最低 iOS 版本或 Swift 語言模式（例如 Recap 刻意用 Swift 5 模式）；用新 API 要看該 App 的 deployment target 或加 `#available`，這也是 swiftui-pro 自己的規則。
- 「一個型別一個檔案」只用在新寫的程式，不要為此重構既有檔案。
- 「避免 UIKit」：既有的 UIKit 橋接（例如 Ledger 的 `SaveWave`）是刻意的，不要改。
- 「不要加第三方套件」跟專案規則一致。

### 新增 Skill

放進 `.agents/skills/<名稱>/`，`ln -s ../../.agents/skills/<名稱> .claude/skills/<名稱>`，再把觸發時機加進這份文件的表格（`CLAUDE.md`、`GEMINI.md` 引用這份，不用改）。步驟見 `.agents/README.md`。不要全域安裝、不要在 `.claude/skills/` 放第二份、不要直接改上游檔案。

## 建置與發佈

- 專案檔都用 **XcodeGen**（各 App 資料夾裡的 `project.yml`），不要提交 `.xcodeproj`
- **沙盒裡沒有 Xcode，CI 就是 App 的編譯器**（Linux 版 Swift 只能跑純 Swift 套件的測試）。改完 push，看 Actions 結果；失敗就讀 build log 修
- Runner：Recap、Screenshots、Ledger（含磁力特別版）、EnRecall、Sweep、DrivePlayer、Atmos、AI Hub、HealthMi 用 `xcode-27`（iOS 27 SDK）；Toolbox、LiveContainer 用 `macos-26`（Toolbox 會自動挑最新的 Xcode）
- 觸發：
  - `build.yml`（Toolbox）只忽略 `Screenshots/**`、`Ledger/**`、`LedgerMagnet/**`、`EnRecall/**`、`Sweep/**`、`DrivePlayer/**`、`Atmos/**`、`AIHub/**` 和它們的 workflow，其他改動在**每個分支的每次 push 都會跑**；只有 push 到 `main` 才更新 `latest` release
  - `recap.yml`、`ledger.yml`、`ledger-magnet.yml`、`enrecall.yml`、`sweep.yml`、`driveplayer.yml`、`atmos.yml`、`aihub.yml`：push 改到各自資料夾時跑，也可手動。`aihub.yml` 只有 main 才發佈 `aihub-latest`（2026-12-14 起：其他分支的建置曾把使用者在裝的版本蓋回舊版），分支的 IPA 在 Actions artifact `AIHub-ipa`。**其他 App 在任何分支 push 都會更新 `*-latest`**（技術債，見 `docs/quality/tech-debt.md`），在分支上改那些 App 時要知道 push 就會發佈
  - `screenshots.yml`：只能手動
  - `livecontainer.yml`、`healthmi.yml`：改到 workflow 本身（或 `LiveContainer/**`）時跑，也可手動並指定上游 ref
  - `quality.yml`：每個 PR、每次 push 都跑品質檢查；每週一跑全 repo 審計。只讀權限、不發佈、不用 secrets
  - GitHub 的 push 事件偶爾沒觸發，用 workflow_dispatch 手動跑；macOS job 偶爾沒拿到 runner 被取消，重跑即可
- Recap、Screenshots、Ledger、EnRecall、Sweep、AI Hub 的 workflow 會在模擬器跑單元測試（AI Hub 另跑 UI 測試、截圖放 artifact `aihub-screenshots`）；純 Swift 套件（FootprintCore、DrivePlayer Core、AtmosCore、HubKit）在 ubuntu 跑 `swift test`
- 發佈用的 workflow（各 App 的 `*.yml`）是正式部署流程：改之前先問使用者，並寫 ADR

### 給使用者 IPA 的規則

每次編譯完，**一律附 GitHub Releases 下載連結**：
`https://github.com/Eason3436/toolbox/releases/download/<tag>/<檔名>.ipa`（上面表格那幾條），並說明目前是哪個 commit／版本。

## 限制與慣例

- **SideStore 免費 Apple ID**：同時最多 3 個 App、每 7 天 10 個 App ID（每個 extension 也算一個）、7 天要重簽。新增 extension 前要想清楚
- SideStore 不接受非 ASCII 的 App 名稱，`CFBundleName`／`CFBundleDisplayName` 要用英文（例如 Toolbox，不是工具箱）
- 不能用 CloudKit、HealthKit 等需要付費帳號的權限
- **SwiftData 不要用預設的 `default.store`**（`.modelContainer(for:)`、沒給 url 的 `ModelConfiguration`）：預設會放進 App Group，在 LiveContainer 裡就是 LC 的 App Group，所有 App 共用同一個檔案，輪流打開會互相把資料表遷移掉（2026-11-18 EnRecall、Sweep 因此掉資料）。一律用 `ModelConfiguration(schema:url:)` 指到 App 自己 Application Support 裡、有 App 名稱的檔案（見 `EnRecall/EnRecall/App/AppDatabase.swift`）
- **使用者不付費 API**（包括 Claude API）。可以用 Apple 裝置端模型（Foundation Models）、Gemini 免費額度、Groq 免費額度。例外：EnRecall 的助理（使用者 2026-11-23 自己要求改用 Claude API）、Recap 的 Claude 供應者（1.2.0，用使用者自己在 App 輸入的 Key）
- 盡量用 Apple 原生框架，不加第三方套件（例外要先問使用者並寫 ADR，例如 PulsoIcon）
- App 圖示用 Icon Composer 格式（`AppIcon.icon`，Liquid Glass）
- 使用者喜歡 Apple 原生、HIG 風格的介面，不要「AI 感」。**Apple HIG 是所有原生 App 的最高設計規範**；動介面前先讀 `apple-design` Skill，規範整理在 `docs/design-system.md`
- 動畫要有目的（回饋、引導、維持空間脈絡），時間要短，而且可以中斷（用 SwiftUI 的 spring／`withAnimation`，不要用固定延遲串動畫）
- 方向用 leading／trailing，不要用 left／right；有方向性的圖示（返回、播放進度、箭頭）要能在 RTL 語系鏡像。數字、金額、日期與時間軸用 `formatted()`／`FormatStyle` 依語系處理，不要手動拼字串
- 觸覺回饋用系統的 `sensoryFeedback`／`UIFeedbackGenerator`（success、warning、error、selection、impact），要跟視覺事件同步，不要過度使用
- Bundle ID 前綴 `com.eason3436.`（例外：DrivePlayer `com.yueze.driveplayer`、Atmos `com.void.atmos`、LiveContainer 跟官方一樣 `com.kdt.livecontainer`，都是指定的，不要改）
- 改 Swift 語言模式、最低 iOS 版本、Bundle ID 或新增 extension 都要使用者同意

## 公開 repo 與權限

- 金鑰、密碼、token、專案 ref、後端網址、個人資料（姓名、帳號歸屬、家人、學校等）都**不能進 repo**，包括 commit 訊息、PR 內文、release 說明、測試資料。網址與金鑰只放 App 內設定＋鑰匙圈或 Actions Secrets（CI 寫成 gitignore 的 `Config/Secrets.xcconfig`）。`quality.py check` 會用 gitleaks 擋
- 不改 GitHub 帳號、repo 設定、分支保護、協作者權限、Actions Secrets；只動這個 repo
- 不改正式部署（Supabase 專案、Edge Function、資料表、排程、Auth 設定）。需要時建 AI Hub 任務交給有權限的 AI，寫清楚到不用再問
- 使用者既有的 EnRecall Supabase 專案（網頁／Android 版的資料）**絕對不能修改、刪除或寫入，也不要再讀**
- 不破壞既有 API、MCP 工具、使用者資料（SwiftData store、App Group 檔案、鑰匙圈、UserDefaults 鍵）

## AI Hub 協作（任務認領、Checkpoint、Handoff）

使用者會在不同 AI 之間切換，大家透過 **AI Hub（MCP 伺服器 `AI_Hub_V2`）** 共用記憶與任務；AI Hub 是唯一權威來源。Notion「AI記憶庫」已停用：不讀、不寫、不刪。完整流程在 AI Hub 記憶 `project.toolbox_repo.workflow`，身分規則與專案背景在 `project.toolbox_repo`。

有 AI Hub 工具時：

1. **開工**：`heartbeat` → `search_memory` 讀 `project.toolbox_repo`、`project.toolbox_repo.workflow`、`rules.*`、`profile.*`、要改的 App 的 `project.<app>`。記憶是摘要，版本、合併狀態以 repo 為準。
2. **找任務**：`list_tasks`。有同一件事的任務就讀它的 checkpoint 接著做；`assigned_agent`＋`lease_until` 還沒過期代表別的 AI 正在做，不要搶。沒有才 `create_task`。
3. **認領**：`claim_task` 拿 20 分鐘租約，之後每次更新都帶最新的 `lease_token`＋`revision`；revision 衝突就重讀再做，租約過期就重新認領。
4. **工作中**：使用者改了偏好或規則、功能完成、commit／push、CI 結果、發現 bug 或限制、做了技術決策時 `update_task`。status 只收 `running`、`waiting`（等使用者處理，不是交接用）、`completed`。checkpoint **整份取代**，每次都要帶上之前的內容。適合長期保存的變更也更新 `project.<app>` 記憶。
5. **登記成果**：PR、release、發佈的檔案用 `register_artifact` 登記在任務上。
6. **收工**：一定再更新一次 checkpoint；做完設 `completed`；要別的 AI 接手用 `handoff_task`，寫清楚到不用再問。

dedupe_key（同一件事永遠同一個 key，不用日期、AI 名稱、隨機值）：

- App 開發：`ai-hub:collab:ios:<app>:<主題>`，`<app>` 用 toolbox／screenshots／recap／ledger／ledger-magnet／livecontainer／lexi／sweep／driveplayer／atmos／aihub／healthmi
- 跨 App、設定、治理：`ai-hub:collab:claude-code:<主題>`（沿用既有命名，任何 AI 都用這個）

checkpoint 欄位：`category`（`ios-app`）、`summary`、`updated_at_taipei`（`YYYY-MM-DD HH:mm`）、`agent`、`app`、`version`、`branch`、`commit`、`completed_steps`、`test_results`、`decisions`、`open_issues`、`resources`（title＋url）、`next_steps`。

沒有 AI Hub 工具或連不上時：不要退回寫 Notion、不要另建平行的記憶系統，照這份文件繼續做，在回覆最後列出「未同步到 AI Hub」的完整內容（日期、台北時間、App、版本、branch／commit、完成事項、測試、問題、下一步），讓使用者或下一個 AI 補寫。沒拿到成功的工具回應前，不能說「已同步」。

API 金鑰、密碼、OAuth token、驗證碼、金額、健康資料不寫進 AI Hub。

## 持續維護

- **重大決定寫 ADR**（新套件、架構、資料格式、CI、規範的改變）：`docs/adr/NNNN-<主題>.md`，格式見 `docs/adr/README.md`。被取代的 ADR 標「已取代」並連到新的，不刪。
- **技術債**：這次不修的問題寫進 `docs/quality/tech-debt.md`（優先度、影響、建議作法）；修好就移到「已處理」並寫日期。
- **定期檢查**：`quality.yml` 每週一跑全 repo 審計，跟 `docs/quality/baseline.json` 比較，結果在 Actions 的 Summary。變差的項目開任務處理或寫進 tech-debt；修掉一批技術債後用 `python3 scripts/quality/quality.py audit --write` 更新基準，跟修改一起 commit。
- **文件跟程式不一致時以程式為準**，順手修文件；`quality.py check` 會標出文件裡指到不存在的檔案路徑。
- 這份文件要保持在 32 KiB 以下（Codex 預設只讀前 32 KiB；`quality.py check` 會擋）。App 的細節寫在 `docs/apps/`。
