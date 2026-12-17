# CLAUDE.md

給 Claude Code 的接手說明。這個存儲庫（`Eason3436/toolbox`）是一位使用者自用的 iOS App 合集：全部用 SwiftUI 寫、用 GitHub Actions 編譯成未簽名 IPA、發佈到 GitHub Releases，再用 **SideStore** 側載到 iPhone。不上架。

使用者寫繁體中文，回覆也用繁體中文。

這份文件是所有 AI 共用的專案說明：Codex、Antigravity 從 `AGENTS.md`、`GEMINI.md` 被導到這裡，一樣照這份做。

## Agent Skills（專案層級，2026-12-17 起）

Skill 原始檔只有一份，在 `.agents/skills/`（Codex、Antigravity 原生讀這裡）；Claude Code 的 `.claude/skills/<名稱>` 是指向它的符號連結，所以本機、雲端都會自動載入。來源、釘選的 commit、授權、審查紀錄、更新方法在 `.agents/README.md`；完整使用規則與衝突處理在 `AGENTS.md`（改規則時三份一起改）。

| 情況 | 動手前先讀（自動載入沒出現時直接讀這個路徑） |
|---|---|
| 新增或修改 Apple 原生 App 的介面（畫面、元件、導覽、版面、配色、字體、圖示、動畫、觸覺回饋、深色模式、Liquid Glass、Widget、Live Activity、App Intents 介面）、介面審查 | `.agents/skills/apple-design/SKILL.md` |
| 撰寫、修改或審查 Swift／SwiftUI 程式（含修 bug、新功能） | `.agents/skills/swiftui-pro/SKILL.md` |
| 介面廉價、AI 感、要「去 AI 味」；做網頁、HTML artifact、Figma | `.agents/skills/de-ai-ui/SKILL.md` |

- 先完整讀 SKILL.md，再照它的說明只載入需要的 `references/`；同時碰到好幾種就都讀（改 SwiftUI 畫面＝`apple-design`＋`swiftui-pro`）。回覆時用一句話說讀了哪些 Skill。
- Skill 的建議是檢查標準，不是改程式的授權：只改任務範圍內的東西，範圍外的問題（例如舊 API）列給使用者決定。
- **優先順序（衝突時上面的贏）**：① 使用者這次明確的要求、這份文件記錄的專案限制與使用者決定（SideStore、不加第三方套件、各 App 的 Swift 語言模式與最低 iOS 版本、已選定的配色主題與介面）；使用者要求違反 HIG 時照做，但先說明違反哪一條 ② **Apple HIG：Apple 原生 App 的最高設計規範** ③ `apple-design` ④ `swiftui-pro` ⑤ `de-ai-ui`。
- `apple-design` 沒附 Apple 的 HIG 原文（Apple 的文字不在 MIT 範圍、repo 是公開的，不轉載）；需要原文時讀 `https://developer.apple.com/design/human-interface-guidelines/<頁面名稱>`。
- `de-ai-ui` 是為網頁寫的，用在原生 App 時只用不違反 HIG 的部分：系統字型＋Dynamic Type（不指定 Inter、MiSans 等）、SF Symbols（不換 Lucide）、`.monospacedDigit()`、系統間距與同心圓角（不硬套 8px 栅格）、各 App 自己的配色檔、Liquid Glass 只在控制層；它的詞庫是簡體，寫出來一律繁體中文台灣用語。
- `apple-design` 說「不要 App 內外觀切換」：Recap、EnRecall、Ledger 的配色主題是使用者要的，不要移除。`swiftui-pro` 預設 iOS 27／Swift 6.4：不要因此改任何 App 的 deployment target 或 Swift 語言模式。
- 新增 Skill：放 `.agents/skills/<名稱>/`，`ln -s ../../.agents/skills/<名稱> .claude/skills/<名稱>`，再把觸發時機加進 `AGENTS.md`、`CLAUDE.md`、`GEMINI.md`。不要全域安裝、不要在 `.claude/skills/` 放第二份、不要直接改上游檔案。

## 分支：所有 App 都在 main

2026-11-08 起，所有 App 都已合併進 `main`，各自在自己的資料夾。下表的「App 分支」是合併當下的快照，之後不會自動更新；新工作直接從 `main` 開分支、改完開 PR 合回 `main`。

| App | App 分支 | 原始碼 | Workflow | Release（下載連結） |
|---|---|---|---|---|
| Toolbox 工具箱 | `main` | `Toolbox/`、根目錄 `project.yml` | `build.yml` | [`latest`/Toolbox.ipa](https://github.com/Eason3436/toolbox/releases/download/latest/Toolbox.ipa) |
| Screenshots 截圖腦 | `screenshots` | `Screenshots/` | `screenshots.yml` | [`screenshots-latest`/Screenshots.ipa](https://github.com/Eason3436/toolbox/releases/download/screenshots-latest/Screenshots.ipa) |
| Recap | `recap` | `Recap/` | `recap.yml` | [`recap-latest`/Recap.ipa](https://github.com/Eason3436/toolbox/releases/download/recap-latest/Recap.ipa) |
| Ledger 記帳 | `ledger` | `Ledger/` | `ledger.yml` | [`ledger-latest`/Ledger.ipa](https://github.com/Eason3436/toolbox/releases/download/ledger-latest/Ledger.ipa) |
| Ledger 磁力特別版 | `main` | `LedgerMagnet/` | `ledger-magnet.yml` | [`ledger-magnet-latest`/LedgerMagnet.ipa](https://github.com/Eason3436/toolbox/releases/download/ledger-magnet-latest/LedgerMagnet.ipa) |
| LiveContainer 捷徑版 | `livecontainer` | `LiveContainer/`（overlay + patches） | `livecontainer.yml` | [`livecontainer-latest`/LiveContainer.ipa](https://github.com/Eason3436/toolbox/releases/download/livecontainer-latest/LiveContainer.ipa)（另有 `LiveContainer+SideStore.ipa`） |
| EnRecall 背單字（主畫面名稱 Lexi） | `main` | `EnRecall/` | `enrecall.yml` | [`enrecall-latest`/EnRecall.ipa](https://github.com/Eason3436/toolbox/releases/download/enrecall-latest/EnRecall.ipa) |
| Sweep 相簿清理 | `main` | `Sweep/` | `sweep.yml` | [`sweep-latest`/Sweep.ipa](https://github.com/Eason3436/toolbox/releases/download/sweep-latest/Sweep.ipa) |
| DrivePlayer 雲端播放器 | `main` | `DrivePlayer/` | `driveplayer.yml` | [`driveplayer-latest`/DrivePlayer.ipa](https://github.com/Eason3436/toolbox/releases/download/driveplayer-latest/DrivePlayer.ipa) |
| Atmos 台灣天氣 | `main` | `Atmos/` | `atmos.yml` | [`atmos-latest`/Atmos.ipa](https://github.com/Eason3436/toolbox/releases/download/atmos-latest/Atmos.ipa) |
| AI Hub | `main` | `AIHub/` | `aihub.yml` | [`aihub-latest`/AIHub.ipa](https://github.com/Eason3436/toolbox/releases/download/aihub-latest/AIHub.ipa) |
| HealthMi（第三方） | `healthmi` | 無，CI 直接 clone 上游 | `healthmi.yml` | [`healthmi-latest`/HealthMi.ipa](https://github.com/Eason3436/toolbox/releases/download/healthmi-latest/HealthMi.ipa) |

`ui-check` 是 Toolbox 早期的舊分支，可以忽略。`claude/project-thread-*` 是改名前的舊分支，內容都已在 `main`，不要再用。

Release 的 tag 每次建置都會被刪掉重建（同一個 tag 永遠放最新版），release 標題會寫是哪個 commit。

## 各 App 功能

### Toolbox 工具箱（`main`）
檔案工具：把檔案丟進來，自動判斷類型、列出能做的事，全部離線。
- 圖片：比例裁切（含 XPan 65:24）、轉檔、壓縮、縮放、移除 EXIF/位置、OCR、去背、QR、拼長圖、轉 PDF 等
- 原況照片：移除影片部分但保留編輯、景深、時間地點
- 影片／音訊：壓縮、轉檔、剪輯、擷取音訊、轉 GIF、語音轉文字（SRT）
- **4K 轉 1080p（保留空間音訊）**：獨立畫面 `Views/DownscaleView.swift`（首頁 ＋ 選單／空白首頁）。PHPicker `.current` 拿原檔 → AVAssetReader/Writer 自己組（不用 ExportSession），影像 HEVC 1080p、音訊與 timed metadata passthrough；碼率規則在 `Operations/Downscale/BitrateCalculator.swift`，單元測試在 `ToolboxTests/`
- PDF：轉 Markdown、合併、拆分、轉圖、加解密碼
- 文件（MD/HTML/TXT/CSV/JSON/Office）：轉 PDF、DOCX、Markdown、繁簡轉換、修亂碼
- **功能包**：JSON 檔把內建積木串成新功能，不用重新打包（格式見 `README.md`）
- 捷徑／Siri（`Toolbox/Intents`）、長時間工作用 `BGContinuedProcessingTask`（系統 Live Activity）；在 LiveContainer 裡另外用 LC 通用即時動態顯示進度（`Toolbox/LiveContainer/`，`LCLiveActivityAttributes.swift` 從 `LiveContainer/overlay` 原封不動複製，Recap 的 `Services/`、Atmos 的 `Services/LiveContainer/` 也各有一份，改了全部一起改，`livecontainer.yml` 會比對）
- **足跡修復**（2026-12-16，使用者的 Footprint Repair 原型＋規格）：匯入 Google 時間軸 JSON（iOS 匯出、semanticSegments、Records、timelineObjects）／GPX → 依 OSM 路網做 HMM 地圖匹配（可跳過離群點）→ 修正偏移、沿路補回缺少的路線 → 修復前／後／疊加比較、拖曳原始點或路線修正（可復原）→ 匯出 GPX（命名空間 `urn:toolbox:footprint-repair:v1`，可關掉標記）。**原始點的時間字串原樣寫回、絕不修改**；補上的點時間依道路預估車速在前後兩個原始時間之間按比例分配（整數秒、嚴格遞增），不是平均分配，也不代表當時路況。核心是純 Swift 套件 `Packages/FootprintCore`（OSM PBF／XML 解析含自己的 inflate、路網、Dijkstra、匹配、修復、GPX、時間軸；Linux 可跑 `swift test`，`build.yml` 的 `footprint-core-tests` 在 ubuntu 跑；`footprint-cli` 是驗證用的命令列）。App 端在 `Toolbox/Footprint/`（`FootprintModel`、`RoadSources`）和 `Views/Footprint/`。路網優先用使用者匯入的本機 `.osm.pbf`（存 Application Support/Footprints/Maps，完全離線）；「下載道路」要使用者確認後才連 Overpass，只送方格範圍、不送足跡。**私人足跡檔不能進 repo、不能上傳第三方**；測試只用程式產生的假軌跡＋`Fixtures/naha-kokusai.osm.pbf`（ODbL）
- 結構：`Engine/`（積木註冊、功能包）、`Operations/`（各類處理）、`Views/`、`Services/`
- iOS 26 起；Bundle ID `com.eason3436.toolbox`；Swift 5

### Screenshots 截圖腦（`Screenshots/`）
AI 截圖管理（對標 Pixel Screenshots），完全離線：PhotoKit 同步截圖 → Vision OCR + Foundation Models（圖片輸入）分析標題與分類 → 搜尋、自然語言問答（附來源截圖）、收藏集自動規則、Share Extension、App Intents。
- iOS 27、Swift 6、SwiftData；target：App + `ShareExtension`（`com.eason3436.screenshots.share`）+ 單元測試
- App Group 透過 SideStore 的 `ALTAppGroups` 取得；CI 用 ad-hoc 簽名嵌入 entitlements
- 6 個階段都完成（2026-11-03）。`Screenshots/README.md` 有逐階段檔案表與驗收步驟
- Workflow 只能手動觸發（workflow_dispatch）

### Recap（`Recap/`）
全天錄音 → 裝置端轉文字 → AI 每日摘要，加上課堂模式。
- 背景錄音（AVAudioEngine，5 分鐘一段 m4a，中斷自動恢復）、SpeechAnalyzer 轉錄、Foundation Models 分段摘要 → 每日 Recap
- 課堂模式：英文即時字幕＋中文即時翻譯；中文課只錄音，下課後轉錄。課表（使用者自己貼上，不要寫死在程式裡，repo 是公開的）決定科目，課後筆記
- AI 供應者：Apple 裝置端 / Gemini（免費額度）/ **Claude**（1.2.0，使用者 2026-12-02 要求；用使用者自己在 App 輸入的 API Key，存鑰匙圈，不進 repo／IPA）；Groq Whisper（免費額度，有每日分鐘上限）提升辨識。Claude：`AI/ClaudeClient.swift`，URLSession 直接打 Messages API（串流 SSE），模型 `claude-sonnet-5-5`（使用者指定）；簡單摘要（最近 N 分鐘重點、每段錄音重點、追問關鍵詞）用 `AIConfig.$light` 切到 `claude-haiku-5-5`（使用者 2026-12-02 指定，Haiku 不送 fallbacks）；「最近 N 分鐘重點」再按一次只送上次之後的新內容（`QuickRecap` 記住上次整理到哪），只送逐字稿文字、不送音檔；`AIConfig.cloudGenerate` 依供應者分派，`usesCloud` = Gemini 或 Claude；追問帶入上限 `askContextTokens`（設定可調）；用量累計 `ClaudeUsage`
- 追問（附引用來源；1.5.0 起 `Views/AskView.swift` 版面照 EnRecall 助理：主色漸層、空白時一句話、依範圍換的建議列、玻璃輸入列，標題切範圍）、Siri App Intents、Live Activity／動態島（widget extension `com.eason3436.recap.widget`）、匯入音訊、完整備份還原（`.recapbackup`）、更新紀錄頁 `Views/ChangelogView.swift`（每次更新加一筆）
- 舊的 Muse／Supabase 同步（`Recap/supabase/schema.sql`）1.9.0 已移除，只剩 `recap_claim` 綁 Token 還在用（AI Hub 同步）
- 介面（1.1.0，2026-12-02 依畫布 https://claude.ai/artifact/9hezYnrx1bSj9hbKZUcAvZ 的合併版）：今天頁＝深色錄音卡＋一天色帶（`DayRibbon`）＋Recap＋待辦／下一節課＋追問，時間軸是一張張卡片（`MomentCard`，待辦直接加提醒事項／行事曆，課堂也在時間軸）；上課畫面「閱讀／字幕」兩種模式（`LectureLiveView`，預設在設定 → 外觀）；即時字幕時螢幕不熄（`isIdleTimerDisabled`），15 秒沒碰進專注畫面（藏導覽列／分頁列／控制列，只留字幕＋摘要鍵，`Theme.oled` 純黑）；課堂的最近 N 分鐘重點會整理「老師提問」（`LectureQA`，英文問題附英文答）；紀錄頁最上面熱度月曆（`ActivityCalendar`）。元件在 `Views/DayViews.swift`
- 配色：`Views/Theme.swift`（`AppPalette` 9 組、淺色／深色各一套，跟 EnRecall 同一批色票；`ThemeStore` 存 UserDefaults；畫面用 `Theme.bg/card/accent/hero/lecture/rec…`，顏色只寫在這個檔案）。List／Form 用 `.themedList()`＋各 Section `.listRowBackground(Theme.card)`
- iOS 27、**Swift 5 語言模式**（刻意選的，避免音訊 tap callback 的 Swift 6 isolation crash）
- 1.5.1：裝在 LiveContainer 裡時，錄音的即時動態改用 LC 的通用格式（`Services/LiveActivityManager.swift`＋`Services/LCLiveActivityAttributes.swift` 副本），沒有暫停／停止按鈕，點了打開 Recap
- 1.7.0（使用者 2026-12-06 的「逐字稿校正、多錄音檔及提醒事項移除」規劃書）：**Claude 逐句校正**（`AI/TranscriptCorrector.swift`）：結構化輸出 `{segments:[{id,text,review}]}`，片段 ID 日常＝行號、課堂＝`LiveLine.id`，依 token 分批（前後文唯讀）、驗證 ID 完整、改太多就留原文標待核對；批次結果快取在 Caches/Corrections（重試不重複付費）；`CorrectionInfo` 記版本（`transcriptRevision` 雜湊）、模型、時間、jobID，原文改了舊結果作廢。原文 `transcript`／`LiveLine.source` 永遠不覆蓋，校正寫在 `correctedTranscript`（一行對一行）／`LiveLine.corrected`。只用 Claude（`ProcessingQueue.autoCorrect`＝Claude＋設定開＋`CorrectionConsent` 同意過），Claude 校正接手後不再跑舊的 Gemini／裝置端整段改寫。**多錄音檔課堂**：`ImportAudioView` 多選、暫存區、拖動排序、取消不建資料；`AudioPart` 加 `name`／`transcribed`／`error`，首尾相接（`AudioImporter.layout`），`Lecture.locate` 累計時間 → 檔案；每個檔案各自轉文字、單獨重試（`retryPart`），有失敗時 `LectureSummary.incomplete`；`LecturePlayerModel` 串播。**移除提醒事項**（EventKit reminders、權限說明、`AddTodoToRemindersIntent`），行事曆保留。測試 `Tests/CorrectionTests.swift`。1.7.1（使用者要求逐字稿乾淨）：校正規則第 2 版（`TranscriptCorrector.rulesVersion`，`CorrectionInfo.rules`）：全形標點、刪口頭禪／重複／雜訊（整句雜訊回空字串＝`LiveLine.isCleared`，日常是空行，顯示和摘要都跳過；變短不擋、變長太多才擋；一批七成以上被清空才算失敗）；review 只標重要但不確定的詞，問號點了有說明（`ReviewMark`）
- 1.8.0（AI Hub 任務 `ai-hub:collab:ios:recap:sync-to-aihub`，2026-12-16）：**同步課堂到 AI Hub**。後端是 AI Hub 那個 Supabase 專案的 Edge Function `recap-sync`（另一個 AI 部署，規格在 AI Hub 任務 ac4e3f2b 的 checkpoint）；App 用「設定 → AI Hub 同步」的 `syncServerURL`＋鑰匙圈 `syncToken`（X-Recap-Token；1.9.0 以前在「Muse 同步」）組出 `<專案>/functions/v1/recap-sync`，網址和 Token 不進 repo。`Services/AIHubPayload.swift`（純 Foundation，白名單欄位：只送課堂，不送音檔、原文 `transcript`、日常錄音；校正版＝Claude 逐句校正且 `correctionIsCurrent`，`transcript_version`＝`claude-rules<N>-src<原文版本>`，沒有就送舊的合併稿 `recap-merged-v1`；`lecture_note`＝`richNotes` 經 `AI/NotesMarkdown.swift` 轉 Markdown，沒有就用重點；錄音 ID 找不到用 `lecture:<UUID>`）、`Services/AIHubSync.swift`（內容雜湊去重、一批最多 20 堂、批次被拒改逐堂、401／4xx／5xx／離線分開處理，狀態存 UserDefaults `aihubSync.*`，刪音檔前記住錄音 ID）、`Views/AIHubSyncViews.swift`（設定 → AI Hub 同步：自動同步開關 `aihubAutoSync` 預設關、測試連線 GET /status、補傳；課堂頁最下面單堂同步）。`ProcessingQueue.runLoop` 結束時 `autoSync()`。測試 `Tests/AIHubSyncTests.swift`（純邏輯也能在 Linux 跑：把 `NotesMarkdown.swift`、`AIHubPayload.swift` 和測試放進暫時的 SwiftPM 套件）
- 1.9.0（使用者 2026-12-16 要求）：**移除詳細課程筆記**（`RichNotes.generate`、`buildRichNotes`、「重新製作詳細筆記」、「用其他 AI 做筆記」匯出／匯入都刪了），課堂只整理重點摘要；`RichNotes.swift` 只剩顯示舊筆記（`richNotes`／`claudeNotes`／`claudeRecap` 欄位留著，舊課還看得到，不要再加回產生筆記）。**移除 Muse 同步**（`RecapSync.swift` 刪掉、`syncEnabled`／`canSync` 刪掉、AI 供應者 `.muse` 刪掉，存的 "muse" 讀回來變 Apple）；Supabase 專案網址、publishable key、連線（`rpc/recap_claim` 綁 Token）搬到「設定 → AI Hub 同步」（`AIHubSync.connect`），UserDefaults／鑰匙圈的鍵名（`syncServerURL`、`syncAPIKey`、`syncToken`）沒換。**中文課（只錄音）的「最近 15 分鐘重點」**：`QuickRecap.recordedLectureText` 先 `flushCurrentSegment()`（課堂模式也可以，這堂課會多一個音檔），把最近 N 分鐘錄音用 `AudioClipper` 切成 5 分鐘一段、同時 3 段在裝置上轉文字（`QuickChunk`），再送摘要；再按一次只轉上次之後的錄音（`lastAudioEnd`）。快速逐字稿不存進課堂，下課後照常完整轉文字
- HealthMi 曾經內嵌在 Recap，已移除（免費帳號拿不到 HealthKit 權限），除非使用者要求不要加回去

### Ledger 記帳（`Ledger/`）
原生 SwiftUI 記帳 App，參考 Cashew 的設計，Liquid Glass。
- 分頁：首頁／明細（列表⇄月曆）／分析／規劃／資產，加浮動 ＋（記一筆、一句話記帳、掃發票）
- 捷徑 App Intent「從通知記帳」：iOS 27 捷徑的「通知」自動化把銀行通知交給 App，Foundation Models 解析商家／金額／分類（失敗退回正規式）；另有「快速記一筆」、「更新資產報價」
- 資產：Yahoo Finance 報價（台股 2330 → .TW/.TWO）＋匯率；帳單（含自動扣款、收入帳單）
- 掃發票（Vision OCR，只存文字不存照片）、MapKit 商家卡片／分店比對、AI 自動分類、Cashew `.sql` 備份匯入、iCloud Drive 資料夾同步（`記帳同步.json`，只合併新增；SideStore 簽名用不了 CloudKit）
- 記一筆鍵盤的「記下」用 DistortionWavesKit（MIT，SPM `Jakubantalik/Libraries.dev` main 分支，使用者 2026-11-11 要求加的）：表單有 UIKit 元件，先拍快照當波浪前一頁（`Views/Components/SaveWave.swift`）
- 主題色可選（12 組配色＋自訂）；圖示用 PulsoIcon（ISC），**只 vendor 用到的約 99 個**在 `Ledger/Ledger/Vendor`，整包加進來會讓編譯超過 20 分鐘
- 使用者偏好：介面安靜、少「AI」字眼、要圖表不要長文字、Tab bar 用原生的
- iOS 27、Swift 5、SwiftData；`com.eason3436.ledger`
- CI 注意：長的 tuple／三元運算鏈會讓 Swift 型別檢查逾時，拆成有型別的 helper
- 更新日誌：`Ledger/Ledger/Views/Settings/ChangelogView.swift`（設定 → 版本）。每次更新加一筆並同步改 `Ledger/project.yml` 的 `MARKETING_VERSION`：大改版動第一碼、新功能動第二碼、只有修正動第三碼

### Ledger 磁力特別版（`LedgerMagnet/`）
2026-11-13 從 `Ledger/`（1.16.1）整包複製出來的另一個 App：磁鐵靠近 iPhone 時，卡片、分類圖示、列表列、膠囊、按鈕被吸過去，拿開彈回。
- 用 iPhone 自己的磁力計（CoreMotion），扣掉地磁後估計磁鐵位置；四個邊的校正存在 UserDefaults。沒用 magnetkit（那是 React 網頁套件，iPhone 不能用）
- 程式在 `LedgerMagnet/Ledger/Magnet/`：`MagnetMath`（純數學、有單元測試）、`MagnetField`（感測器）、`Magnetic`（`.magnetic()` modifier、光暈）、`MagnetSettingsView`（設定 → 磁力、校正）
- Bundle ID `com.eason3436.ledger.magnet`、顯示名稱 Magnet；資料跟原本的記帳分開。原本 `Ledger/` 的修正不會自動同步過來
- `MARKETING_VERSION` 從 1.17.0 起算，更新日誌一樣在 `Views/Settings/ChangelogView.swift`

### LiveContainer 捷徑版（`LiveContainer/`）
[LiveContainer](https://github.com/LiveContainer/LiveContainer)（AGPL-3.0）的修改版。使用者把自己的 App 裝在 LiveContainer 裡跑，但裝在裡面的 App 的捷徑動作系統看不到，所以在 LiveContainer 自己的 App Intents 延伸功能加了動作：開啟裡面的 App、傳資料到 App 收件匣、記帳：從通知記帳／快速記一筆。背景動作把 JSON 放到 `<guest home>/Library/LCShortcutInbox/`，Ledger 回到前景時讀取（`Ledger/Ledger/Services/LiveContainerInbox.swift`）。另加「App 更新」：比對 GitHub release asset 的 `updated_at`，一鍵更新上面這些 App。另加即時動態：裡面的 App 用通用格式 `LCLiveActivityAttributes` 開即時動態，由 `LiveContainer/LiveActivityWidget/`（CI 另外用 XcodeGen 編、複製進 PlugIns）畫在動態島。欄位只能加、而且都要是 optional（新舊副本互通），加了要同步 Recap、Toolbox、Atmos 的副本和 `LiveContainer/README.md` 的欄位表。
- 新檔案放 `overlay/`（複製進上游），修改用 `patches/*.patch`（git apply）；上游 commit 釘在 `9108ae6`，可用 workflow_dispatch 輸入換
- 上游缺的翻譯放 `strings/<語言>.json`，CI 用 `scripts/merge_strings.py` 合併進 `Localizable.xcstrings`（不要用 patch 改那個 3 萬行的檔案）
- Bundle ID 跟官方一樣（`com.kdt.livecontainer`），會覆蓋原本的；安裝時要選「保留 App 延伸功能」
- 細節見 `LiveContainer/README.md`

### EnRecall 背單字（`EnRecall/`，主畫面名稱 Lexi）
給使用者家人用的學測背單字 App（使用者另有一個 EnRecall 網頁／Android 版，資料在他自己的 Supabase）。依「EnRecall iOS 版 開發規劃書」分 M1–M6 做。
- 從單字商店下載學測 Level 1–6、學測片語總表 → FSRS 複習；Claude App 透過 MCP 連接器把單字丟進收件匣，App 打開時領取
- **絕對不能修改、刪除或寫入使用者既有 EnRecall Supabase 專案的資料表**（另一個帳號；ref 不寫在公開 repo，要用時以 Supabase MCP 的 list_projects 查或問使用者）。要動資料表先問使用者
- **這個 repo 是公開的：專案 ref、網址、金鑰、密碼、使用者個人資料都不能進 repo（含 commit 訊息）**。2026-11-17 已改寫整個 git 歷史把它們清掉。單字包在 EnRecall 專案的 Storage bucket `packs`（0.17.0 起改私有）：App 經過 iOS 後端的 Edge Function `enrecall-packs` 下載，要帶使用者在 App 輸入的下載密碼（`Services/StoreAccess.swift`，存 Keychain），規格在 `EnRecall/supabase/DEPLOY-6.md`。2026-11-18 起單字庫改成**複製一份**到 iOS 後端自己的私有 bucket `packs`，`enrecall-packs`／`enrecall-mcp` 只讀自己專案（`EnRecall/supabase/DEPLOY-7.md`，App 不用改）。這份就是 iOS 單字庫唯一的來源：使用者 2026-11-18 說不會再更新原本的單字庫、也不會再動 Android／網頁版 EnRecall 的 GitHub，所以不用同步，也不要再去讀或改 EnRecall 專案和 Android 版的 repo
- iOS 後端（`ios_devices`、`ios_inbox`、配對碼 RPC、Edge Function `enrecall-mcp`）放在**另一個帳號的新 Supabase 專案**，由使用者的 Muse 部署；規劃書在 `EnRecall/supabase/DEPLOY.md`。網址與 anon key 放在 GitHub Actions Secrets（`ENRECALL_SUPABASE_HOST`、`ENRECALL_SUPABASE_ANON_KEY`），CI 寫成 `Config/Secrets.xcconfig`（gitignore）讓 `App.xcconfig` include；沒設 secrets 時從目前發佈的 `EnRecall.ipa` 的 Info.plist（`ERSupabaseHost`、`ERSupabaseAnonKey`）讀回同一組值；連那個也讀不到才只編譯測試、不發 release
- 不登入、不做雲端同步；不做新手引導，空狀態只有一行字。AI 只有「助理」聊天頁（0.22.0，使用者 2026-11-23 的規劃書；同一天要求改用 **Claude API**，這是使用者自己決定的付費 API）：分頁列正中間那一頁（0.23.0 起；牌組頁同時移到設定最上面的「牌組」，`Route.decks`），`Features/Assistant/`。`claude-opus-5-5`（設定在 `AssistantConfig.swift`：一般模式 effort `medium`、精準模式 `high`），Messages API 的 tool use 呼叫 App 內的工具（跟 MCP 同名、同參數：lookup_words、add_words、get_words、list_words、lookup/add/list_patterns、overview、analyze_learning、read_docs，加 report_image_content、make_pdf），工具直接讀寫本機、不經過收件匣；add_words／add_patterns 先出確認卡。**對話紀錄只能往後加**（preserved thinking：改到前面的對話，後面的思考區塊就對不上）：模型回傳的 content（含 thinking 和 signature）原樣存、原樣送回；圖片在同一次請求的工具迴圈裡照送，迴圈結束才換成辨識文字，同時拿掉之前所有的思考區塊（`ChatSession.retireRecognizedImages`）；系統提示、工具清單固定不變（也讓提示快取命中）。請求帶 `fallbacks: "default"`、`drop_block`、自動 `cache_control`。離開 30 分鐘重置；一次最多 8 輪工具。make_pdf 用 App 自己的講義版面（`HandoutMaker.render`）。API key 不在 App：經過 iOS 後端的 Edge Function `claude-proxy`（`supabase/functions/claude-proxy/index.ts`，用官方 TypeScript SDK；規格 `supabase/DEPLOY-9.md`，由 Muse 部署；驗證用下載密碼＋配對碼；主要 key 帳單／認證有問題才換備用 key）。單字庫查詢 `Tools/LibraryIndex.swift`：App 裡的卡＋還沒下載的包（經 enrecall-packs 抓、快取在 Caches）。助理執行中的進度列（`ChatComponents/MessageViews.swift` 的 `ProgressLine`）用 Recap 那個 ThinkingOrbsKit 光球（0.26.0，使用者 2026-12-02 要求；SPM `Jakubantalik/Libraries.dev` main 分支），`ProgressLine.orb(for:)` 依步驟文字挑動畫。0.26.1：請求走背景 URLSession（`Claude/AssistantTransport.swift`，body 寫成暫存檔上傳；`sessionSendsLaunchEvents = false`，因為在 LiveContainer 裡被叫醒的是 LC），關螢幕後系統繼續傳，回到 App 才交回；在背景要開新請求時等回到 App 再送（背景開的會被系統延後），離開途中斷線就回來後自動重送（`maxAutoRetries`）；還在跑的對話離開超過 30 分鐘也不重置。加速：辨識單字表時 transcript 只列英文字、和 lookup_words 同一輪呼叫，add_words 的 found 字只給 word＋library_word_id（lookup 也不回例句）。單字確認卡只列前 6 個（`WordProposalView.inlineLimit`），其餘在「全部 N 個字」的 List sheet；工具卡片不再留 trailing 空白（只有文字泡泡留）；`erCard()` 只有 elevated 才加陰影（透明陰影也會讓長卡片離屏繪製）
- UI 照設計稿 https://claude.ai/artifact/JenUMptsrMx7mLauGdTiKh ；顏色全部在 Assets 的 colorset（`Color.er.*`，`DesignSystem/Theme.swift`），畫面程式碼不准有 hex、`Color.white`、`Color.black`；玻璃只用在控制層；每個畫面都要淺色、深色兩個 `#Preview`（`PreviewData` 的 in-memory container）
- 沒用 supabase-swift，網路都用 URLSession
- **考前清單／自主單字書（0.27.0，使用者的「Lexi／考前清單與學習流程規劃書」）**：`CFBundleName`／`CFBundleDisplayName` 改成 `Lexi`，Bundle ID、資料夾、`EnRecall.store` 都不變。首頁「學習路徑」兩列：考前清單（`Features/Exam/`）、自主單字書（`Features/Wordbook/`），分頁還是五個。清單就是 `Deck`（`studyPurposeRaw` exam／wordbook，nil 讀成 wordbook；`examSourceRaw`、`examSourceLabel`、`examDate`），每個字的排定日和「這份清單的任務完成」放在 `DeckLink`（`scheduledDate`、`assignmentCompletedAt`）；清單自己的卡（從 Claude 匯入建在清單裡的）也補一筆連結（`ExamAssignments.ensureLinks`，不建卡、不改 ID）。`Services/ExamStudyPlanner.swift`：今天到考試前一天平均分（`N/D`，餘數給前面的日子），考試日不排，只排 nil 的、未完成的；逾期留原日期；改考試日要使用者看過預覽、確認才 `reschedule`；只有加字（清單加字、`InboxImporter` 匯入、字典「放進其他牌組」）才排新字，打開畫面不重排。一般複習（`StudyPlanner`／`StudyForecast`）用 `Deck.plannerMode`：考前清單不出新卡、到期複習照常。FSRS 仍在 Card 上跨牌組共用，作答只完成當前清單的連結。3／5／專注都是 `ReviewView`（`ReviewSession.scope`／`batch`／`resume`），每評一張就存（卡片 FSRS＋清單連結同一個 context），回合的固定字序和游標存在 `Services/ReviewSessionStore.swift`（UserDefaults `reviewSession.<deckID>`），背完或放棄才清；複習期間 `StudySummaryCache.hold()` 暫停重算，關掉才 `release()`。舊 store 升級測試 `Tests/MigrationTests.swift`（用 0.26.1 的 schema 寫一份再用新 schema 開）
- **介面改版（0.28.0，使用者在畫布 https://claude.ai/artifact/LVEM3iBjfBGoiuf3yer2Ta 選 H1＋L1–L3，其他全用）**：首頁＝「今天一件事」（`HomeView` 的 `NextStepCard`：有考前清單今天要背就是它，否則今日複習；`StudyScope.examDue`＝逾期先、再今天）；清單總覽 `ExamListsView`（`ExamListCard`、`ExamProgressBar`）；清單詳情 `ExamListDetailView`＝完成環＋每天份量（`ExamStudyPlanner.dayLoads`）＋逾期／今天／未安排，底部 `DueStudyBar`；改考試日 `ExamRescheduleSheet`（`ExamStudyPlanner.comparison` 前後對照，確認才 `reschedule`）。複習：卡片標籤（逾期／今天新進度／提前背）、`RoundProgressBar`、一輪結束 `RoundSummaryView`（再 3 個／背完剩下的，在同一個 ReviewView 換 session）、情境回想（`Services/Cloze.swift`，設定鍵 `clozeFront`，從複習右上角選單開）。分類練習移到 `WordbookView`。測試 `Tests/RedesignTests.swift`
- **單字 PDF（0.29.0，使用者要求）**：首頁「單字 PDF」點了先開設定（`HandoutView`），不再一鍵照上次設定做。範圍「牌組」可以多選（`HandoutOptions.deckIDs`，AppStorage `handoutDeck` 存一行一個 id），字數 Stepper 5–300；紙張「對折小書」（`HandoutPaper.booklet`，使用者要的是把紙變小、像書一樣，一頁放更多字：HTML 加 `bk`、zoom 0.68，`PDFRenderer` 印成 A5，`BookletImposer` 照騎馬釘頁序兩頁並排到 A4 橫，雙面短邊翻頁；印表機鍵用 `UIPrintInteractionController` 自動設 `duplex = .shortEdge`）。印過的字記在 `Services/Handout/PrintHistory.swift`（Application Support/`HandoutHistory.json`，不放 SwiftData），`HandoutMaker.make` 和助理 make_pdf 做好就記；預設跳過印過的（`includePrinted` 每次打開都是關的），可以取消最近一批、全部清除（要確認）
- **介面 0.30.0（使用者 2026-12-04 依畫布 https://claude.ai/artifact/Y8cc8VLCe6i9joox5tLSDf 要求）**：分頁列黑白（`RootView` 的 TabView `.tint(Color.er.text)`，各分頁 NavigationStack 自己 `.tint(Color.er.primary)`），助理在背景還沒回完時分頁圖示換 `ellipsis.bubble`；主題色只留給主要按鍵、評分、狀態色，其他按鍵／圖示用 `Color.er.text`。助理頁：空白只有置中一句話，`InputBar` 是一整條膠囊（＋選單含掃描／照片／常用問題 `QuickPrompt`，右邊空白時相機、有內容時送出），左上模式選單、右上新對話、不顯示標題。**有輸入框的地方都要能往下拖收鍵盤**：`RootView` 設 `.scrollDismissesKeyboard(.interactively)`（環境值），子畫面不要再設 `.never`；助理輸入列上往下滑也收
- iOS 27、Swift 5、SwiftData；`com.eason3436.enrecall`；只有 App 本體（widget 在 M6 才加，要用 SideStore 的 ALTAppGroups）
- 進度：M1–M5 完成（2026-11-16）：商店下載 .json.gz 自己解壓（`Services/PackLibrary.swift`）、FSRS-5 排程（`Services/FSRSScheduler.swift`）、複習存檔與復原、從 Claude 匯入。M6（通知、桌面小工具）待做。更新單字包只改字義例句、不動 FSRS；已從 Claude 匯入的單字庫字留在原牌組。單字完整內容（搭配、句型、近義／反義、易混淆、相似字比較 `similar-levelN.json`、常見錯誤、字源）以 JSON 存在另一個 model `CardContent`（不要放回 Card：統計會把所有卡讀進來，會讓評分卡頓；`Models/CardDetail.swift` 寬鬆解碼）；改格式就把 `PackInstaller.contentFormat` 加 1，App 啟動時會在背景重裝舊格式的包、進度不動。複習頁用自己的 ModelContext，關閉／切背景才存檔；卡片背面用分頁顯示完整內容，上方時間軸可回頭看、改評分，「混合／新字／複習」切換。更新日誌：`EnRecall/EnRecall/Features/Settings/ChangelogView.swift`（設定 → 關於 → 更新日誌），每次更新在最上面加一筆並同步改 `EnRecall/project.yml` 的 `MARKETING_VERSION`。主畫面分頁列只放圖示（使用者要求）。例句裡的目標字用 `Services/Highlighter.swift`（含變化形）加螢光底色。學習紀錄：`Services/StudySnapshot.swift` 回到前景／進背景／複習存檔後呼叫 RPC `ios_push_snapshot` 整份上傳（設定可關），MCP 的 overview／analyze_learning／list_words／get_words／read_docs（PDF 講義）規格在 `EnRecall/supabase/DEPLOY-3.md`，由 Muse 部署。測驗（`Features/Quiz/QuizView.swift`、`Services/QuizBuilder.swift`）：中翻英／英文填空用單字包的 `quiz-levelN.json`（存在 `CardDetail.quiz`），片語、句型用例句挖空；不改 FSRS，只有「答錯的字排進今天的複習」會把到期日提前。句型卡：`DeckCategory.pattern`，內容 `Models/PatternDetail.swift` 存在 `CardContent`，從收件匣 `kind = 'pattern'` 匯入；後端句型庫 `ios_patterns` 與 MCP `lookup_patterns`／`add_patterns`／`list_patterns` 規格在 `EnRecall/supabase/DEPLOY-4.md`。複習時切換混合／新字／複習只影響下一張起。卡片背面單字下面的「≠ 易混淆字」：`Services/Lookalikes.swift`，先用單字包的 confusables／similar，再用編輯距離從自己牌組找拼字像的字（不用向量模型），複習開始時在背景建索引。發音：`Services/SpeechService.swift`，設定 › 發音（`Features/Settings/VoicePickerView.swift`）選聲音（`speechVoice` 存 identifier，空＝自動挑最好的 en-US）和語速（`speechRate`，預設語速的倍數）；Siri 聲音 Apple 不開放給 App。字典（`Features/Dictionary/DictionaryView.swift`）：大搜尋框，按搜尋才查（單字／片語／句型分組），沒搜尋時推薦幾個字；旁邊的按鈕拍照或選照片 → `Services/PhraseSpotter.swift`（Vision 認字＋比對片語總表與句型卡，不用 AI）→ `PhraseScanView`。一張卡多個牌組（0.12.0）：`Card.deck` 是原本的牌組，放進別的牌組用 `Models/DeckLink.swift`（`Deck.activeCards` 含連過來的卡、`orderedActiveCards` 照牌組自己的順序）；收件匣送來 App 已有的字會連過去，不再略過；原本的牌組不能移除；快照多 `cards[].decks`、`card_ids`，MCP 規格在 `EnRecall/supabase/DEPLOY-5.md`。單字 PDF（0.13.0，跟 Android 版一樣的講義／自測卷／速查表，App 裡自己產生、不經過 Claude）：`Services/Handout/`（`HandoutBuilder` 挑字、`HandoutHTML` 排版、`PDFRenderer` 用 WKWebView 印成 A4 加頁尾），畫面 `Features/Handout/HandoutView.swift`；首頁「產生」照上次設定一鍵做好、QuickLook 預覽。從 Claude 匯入的牌組與單字不標來源（使用者要求）。0.14.0：PDF 版面改成自己的（使用者要求不要跟 Android 一樣）：講義雙欄字卡、自測卷答案在右邊折起來那欄、速查表照熟悉度分組，強調色 `HandoutStyle` 跟著 App 配色。配色主題（設定 → 外觀）：`AppPalette`＋`@Observable ERPalette`（`Color.er` 讀到的顏色會被 Observation 追蹤，換主題整個 App 重畫），色票取自設計師公開的配色（Nord、Rosé Pine、Everforest、Flexoki、Radix Sand＋Bronze、Gruvbox Material、Solarized、Iceberg、Melange），`EnRecall/scripts/palettes.py` 產生 `Assets.xcassets/Themes/<名稱>/`，要改色改腳本重跑，不要手改 colorset；大面積底色（背景、卡片、框線、首頁深色卡）在腳本裡用 OKLCH 壓彩度（淺色 C≤0.012、深色 ≤0.026，使用者說背景不要太黃）。牌組卡的暫停是分段選擇旁邊獨立一顆鍵（`Deck.isPaused`／`runMode`，`resumeModeRaw` 記暫停前的模式）。自訂牌組可「新卡一次出完」（`Deck.newCardsAll`，0.16.2：不看每天新卡、也不佔全部上限；使用者說背雜誌不分一天幾個字，從 Claude 匯入的新牌組預設打開）。首頁、牌組頁的今日數字用 `Services/StudySummaryCache.swift`：卡片讀成值存起來，只在 Card／ReviewLog／DeckLink 存檔（`ModelContext.didSave`）後重讀，改牌組設定只重算；牌組卡的進度數字拆成子 View，按鍵才不會卡（以前每按一下就重讀幾千張卡）。評分鍵（`RatingBar`）：同一塊玻璃用 `glassEffectID` 分開／融回上次按的那顆，跟卡片、時間軸共用 `RatingBar.morph`。分頁列不縮小（`.tabBarMinimizeBehavior(.never)`，使用者要求）。App 圖示（0.16.0）：灰藍底、斜放的後卡＋白色字卡上一個順時針循環箭頭（`AppIcon.icon/Assets/front.svg` 由弧線＋折線箭頭組成）。M6（0.15.0）：App 裝在 **LiveContainer** 裡（使用者說的），所以通知、小工具都要經過 LiveContainer：每日提醒 `Services/ReminderScheduler.swift` 每次用完 App 就排好接下來 7 天（字數用 `StudyForecast` 預估，沒字要背的那天不排），要在 LiveContainer 打開這個 App 的「修復本地通知」；桌面小工具不在 EnRecall 裡，是 LiveContainer 的通用小工具 `LiveContainer/LiveActivityWidget/LCAppWidget.swift`（跟即時動態同一個 extension），EnRecall 用 `Services/LiveContainer/HomeWidgetPublisher.swift` 把 `LCWidgetSnapshot`（從 LiveContainer 原封不動複製）寫到 LiveContainer 的 App Group `LCWidgets/`

### Sweep 相簿清理（`Sweep/`）
依使用者的「照片／影片清理 App 開發規劃書（自用版）」做的相簿清理 App（2026-11-17）。照片頁每次隨機抽一組，先攤成扇子從底部浮上來（`FanView`），點一下用 zoom 轉場（fullScreenCover，不要改回 push：藏分頁列會讓返回時排版跳）進整理畫面（`PhotoDeckView`）：往左下一張、往右上一張、按住往上拖時假動態島變大、放開吸進動態島（`Features/Shared/DynamicIsland.swift`，在動態島位置畫純黑膠囊）、可復原、兩指捏小看前後 3 天（`DayGridView`）；影片頁是直向分頁短影音（最多 3 個 `AVPlayer`）。刪除一律「先標記、再批次刪除」（`Services/DeletionQueue.swift`），系統確認視窗只跳一次。
- 分類：照片／截圖／自拍／原況照片／動圖（自拍、動圖用系統智慧相簿）；統計只分照片、截圖、影片三類
- SwiftData：`ViewedAsset`（`assetID`、`wasDeleted`；`id`／`isDeleted` 會跟 SwiftData 撞名）、`CleanStats`；設定用 `@AppStorage`（`Services/Settings.swift`）
- 照片資訊在卡片背面：點照片或下方膠囊翻面（`PhotoInfoView`，往上拖是刪除，所以不是往上拉；背面一直掛著、資訊在背景先讀、地圖用 MKMapSnapshotter，翻面才不卡）；後面那張平常淡、模糊，拖動時才變清楚；影片照原比例放在狀態列和進度條之間，其餘用同一個 AVPlayer 的第二個 layer 放大＋模糊填滿；照片分頁整個用深色配色（背景是模糊照片壓暗）；地名用 `MKReverseGeocodingRequest`
- iOS 27、Swift 5；`com.eason3436.sweep`；只有 App 本體，沒有 extension
- 更新日誌：`Sweep/Sweep/Features/Settings/ChangelogView.swift`（統計 → 齒輪 → 更新日誌），每次更新加一筆並同步改 `Sweep/project.yml` 的 `MARKETING_VERSION`
- 細節、跟規劃書不同的地方、驗收步驟見 `Sweep/README.md`

### DrivePlayer 雲端播放器（`DrivePlayer/`）
依使用者的「DrivePlayer 開發規劃書（第一階段：MP4／MOV）」做的 Google Drive 影音播放器（類似 Infuse）。M0–M6 都寫完（2026-11-21），實機驗收待使用者確認。
- 播放：AVPlayer → `LocalStreamProxy`（NWListener 只聽 127.0.0.1，每個請求帶最新 token 轉送 Range 到 Drive；token 一小時過期，不能直接塞進 AVURLAsset）。`PlaybackEngine` protocol 是給第二階段 MPVKit（MKV）預留的
- `Packages/Core`：純 Swift（不准 import UIKit／AVFoundation／SwiftUI／SwiftData），沙盒可以裝 Linux 版 Swift 跑 `swift test`（`curl` swift.org 的 ubuntu24.04 tarball 解到 /opt/swift）；CI 另外在 ubuntu-latest 跑
- Google 登入（GoogleSignIn-iOS，SPM，規劃書唯一允許的第三方套件）：iOS 用戶端 ID 寫在 `Config/App.xcconfig`（使用者的 Muse 2026-11-21 在 Google Cloud 建的；iOS 用戶端沒有 secret、本來就在 IPA 裡，所以放 repo）。有設 Actions Secret `GOOGLE_CLIENT_ID` 時 CI 寫成 `Config/Secrets.xcconfig`（gitignore）蓋過去
- **TMDB API Key 不編進 IPA**（使用者 2026-11-21 要求不要公開；Release 是公開的）：在 App「設定 → TMDB」輸入，`/configuration` 檢查後存鑰匙圈（`Util/Keychain.swift`）。不要再把它加回 Secrets／Info.plist
- **Bundle ID 是 `com.yueze.driveplayer`**（規劃書指定，Google OAuth iOS 用戶端綁這個），不是 `com.eason3436.` 前綴；使用者照規劃書用 Sideloadly（不改 Bundle ID）安裝
- iOS 18 起、**Swift 6 語言模式**（strict concurrency complete）；SwiftData 存在 `Application Support/DrivePlayer.store`
- 0.3.0（使用者給了參考 App 的截圖）：詳細頁整張海報＋片名 logo＋海報主色底（`UI/Detail/DetailComponents.swift`）、規格 logo、播放／字幕設定（`Util/Prefs.swift`、`UI/Settings/PlaybackSettingsView.swift`、`SubtitleSettingsView.swift`）、外掛字幕自己畫（`Core/Subtitles.swift`、`Player/PlayerView.swift`）、全 App `softScrollEdges()`。TMDB 資料加欄位時把 `MetadataMatcher.metadataVersion` 加 1，讀規格加欄位時把 `SpecProbe.version` 加 1，舊資料會自己補
- 0.4.2：MP4 裡只有杜比 TrueHD 音軌時，代理把它換成邊播邊解的 PCM（`Packages/Core/Sources/Core/TrueHD/`，解碼器照 FFmpeg mlpdec 移植、LGPL；`App/Streaming/TrueHDTranscoder.swift`），播放器還是 AVPlayer。DTS 還是不行
- 0.5.0：播放前的載入畫面（片名 logo 當進度條，`Player/PlayerLoadingView.swift`）；音軌選單（`Core/AudioTracks.swift`，電影記 `MediaItem.audioTrackChoice`、劇集記 `Show.audioKey`），所有 TrueHD 音軌都轉；首頁輪播海報不動、logo 層滑動，首頁底色跟著輪播海報的主色（`CarouselTint`）
- 0.6.0：多音軌的 MP4 沒排成擇一播放（alternate_group 0、全部 enabled）時 AVPlayer 會全部一起播、聲音重疊：代理改 tkhd（`Core/AudioAlternates.swift`，TrueHD 轉換的新 moov 也套）；播放中點一下畫面，右上角音軌鍵換音軌（`PlayerView.swift` 的 `AudioMenuButton`；0.6.1 起跟著系統控制列顯示，`systemControlsVisible` 看畫面上有沒有系統的控制鍵），選的記到跟詳細頁同一份
- 0.4.0：首頁推薦輪播＋分類（類型／評分／年代／分級）、詳細頁用 TMDB 無字海報疊 logo、集數橫排、「不需要配對」（`MatchState.ignored`，放首頁「其他影片」）。更新日誌：`DrivePlayer/App/UI/Settings/ChangelogView.swift`（設定 → 關於 → 更新日誌），每次更新加一筆並同步改 `DrivePlayer/project.yml` 的 `MARKETING_VERSION`
- 細節、跟規劃書不同的地方、驗收步驟見 `DrivePlayer/README.md`

### Atmos 台灣天氣（`Atmos/`）
依使用者的「Atmos — 台灣個人天氣 App 開發規劃書 v1.0」（2026-12-10）做的個人天氣 App。階段 0（可行性）報告在 `Atmos/docs/PHASE0.md`，資料集 manifest 在 `Atmos/docs/datasets.json`。
- 使用者的決定（2026-12-10）：**路線 B**（免費側載、不架後端、沒有 APNs；打開 App 時判斷、自動開即時動態倒數）；CWA 授權碼、環境部 API Key 使用者自己申請，在 App「設定 › 資料來源」輸入、存鑰匙圈，**不進 repo／IPA**；**裝在 LiveContainer 裡**；名稱 Atmos、**Bundle ID `com.void.atmos`**（使用者指定，不是 com.eason3436 前綴）
- 資料：CWA 公開 S3（`cwaopendata.s3.ap-northeast-1.amazonaws.com`，不用金鑰、支援 Range），失敗時有授權碼就走 fileapi；格點（雷達 O-A0059-001、1 小時 QPF F-B0046-001）只用 HTTP Range 抓附近幾列（`If-Match` ETag 防止讀到一半換檔）；整檔資料（測站、鄉鎮預報、警特報、AQI）存 Application Support/Atmos/Feeds，條件式下載（304）、離線顯示舊資料（`Services/Feed.swift`）
- 一小時降雨：雷達合成回波現在＋30 分鐘前（`history/Observation/<台灣時間>compref_mosaic.xml`）→ 移動向量 → 外延 60 分鐘 → Z-R 換雨強 → `RainEngine` 狀態機（遲滯記憶存 UserDefaults，同一張雷達圖重算不累加）。只有 QPF 時只顯示 1 小時累積量，不假裝逐分鐘。雨強分級是 App 自訂，畫面要標明
- `Packages/AtmosCore`：純 Swift，Linux 可跑 `swift test`（沙盒有 /opt/swift），CI 在 ubuntu 也跑；格點 TWD67 換算、解析、外延、狀態機、368 鄉鎮（`Resources/towns.json`）、日出日落、`RainSummary`（畫面和即時動態共用的文字）都在這裡，要改邏輯先改這裡加測試
- 即時動態用 LC 的 `LCLiveActivityAttributes`（`bars`／`barsStart`／`barStep` 畫接下來每 10 分鐘的雨，2026-12-10 為 Atmos 加的欄位，LiveContainer 的 widget 一起改）；小工具用 `LCWidgetSnapshot`（`Services/WidgetPublisher.swift`）
- iOS 26 起、Swift 5 語言模式（AtmosCore 是 Swift 6 套件）；地點清單存 `Application Support/Atmos/places.json`，沒用 SwiftData
- 更新日誌：`Atmos/Atmos/Features/Settings/ChangelogView.swift`，每次更新加一筆並同步改 `Atmos/project.yml` 的 `MARKETING_VERSION`

### AI Hub（`AIHub/`）
依使用者的「AI Hub for iOS 原生應用程式開發規格書 v1.0」（2026-12-13）做的 AI Hub 後端原生管理介面。Phase 1A 完成；0.2.0（2026-12-13）接上已部署的 `ai-hub-ios`：讀取骨架（`DesignSystem/HubSkeleton.swift`）、每頁更新鍵、401 刷新一次、逾期回登入頁（email 先帶）、403 提供重新登入、斷線恢復自動重讀；0.3.0 加 Agent 管理（V2）；0.4.0 加記憶管理（V3）、Memory Graph（V4）、共用任務中心（V5）。細節、未驗證項目見 `AIHub/README.md`。
- **沿用既有 Supabase 後端，不准重建資料庫、改 Recap、改 MCP 權限／排程／Auth provider／管理白名單**。專案網址、ref、publishable key 不進 repo：使用者在 App 登入頁「輸入後端設定」貼上（先打 `/auth/v1/settings` 確認，存 Keychain；`Features/Login/BackendSetupView.swift`、`Core/Configuration/BackendSettings.swift`），也可選用 Actions Secrets（`AIHUB_SUPABASE_HOST`、`AIHUB_SUPABASE_PUBLISHABLE_KEY`）由 CI 寫 `Config/Secrets.xcconfig`（gitignore）。這個專案不在 Supabase 連接器看得到的帳號裡，這個環境也改不了 Actions Secrets
- 已部署的 V1 `ai-hub-control-center` 只允許本機網頁 Origin，原生 App 一定 403：**不准偽造 Origin**、不准把 App 指到它。原生唯讀 API **`ai-hub-ios` 已部署**（使用者 2026-12-13 告知，V1、權限測試已過；不用再部署後端）：`HubConfiguration.nativeFunctionDefault`，`AIHUB_NATIVE_FUNCTION`（Actions variable）不設就用它。overview／workspace（唯讀）；0.3.0（使用者 2026-12-13 告知 V2 已部署）加 `agents`／`agent_update`：設定 → Agent 管理（`Features/Agents/`），能不能編輯只看伺服器的 `manageable`（不寫死 Agent），寫入前確認、成功後重新讀取、409 重新載入不覆蓋、寫入不自動重試（`HubAPIClient.call(isWrite:)`）
- 0.4.0（使用者 2026-12-13 告知 V3／V4／V5 已部署，Notion 記憶庫已匯入 105 筆）：記憶分頁 Graph／Library／Timeline（預設 Graph，`Features/Memories/`、`Features/MemoryGraph/`），任務分頁「共用任務／最近任務」（`Features/Tasks/TaskCenterView.swift`，最近任務＝原本的列表）。寫入都經過 `Core/State/MemoryStore.swift`（`MemoryStore`／`TaskCenterStore`，結果是 `HubWriteOutcome`：409＝`.conflict` 重讀不覆蓋、不確定＝重讀不重送、寫入後 `changeToken` 加一讓畫面重讀）。分享範圍只能改成 personal／private，App 不會把記憶擴大成 shared（`MemoryVisibility.allowedTargets`）；沒讀到正文或版本號不開放編輯；不做永久刪除。圖譜的分類中心是前端依 scope 產生（虛線），伺服器 links 才是關聯（實線），兩者不混；佈局 `HubKit/Utilities/ForceLayout.swift`（純 Swift、可測）。任務只有 `TaskStatus.Kind.waiting` 能重新開放（`CollaborationTask.isRequeueable`）；checkpoint 欄位都可能沒有，不推算進度。V3–V5 的真實回應格式還沒比對過，解碼全部寬鬆（`HubKit/Models/JSONReader.swift`）
- 0.5.0（使用者 2026-12-14 的「affectUI 八項元件原生整合」任務）：參考 affectUI 公開文件的功能概念、SwiftUI 獨立實作（不買、不下載它的程式碼、不用 WebView）。任務分頁分段改成 共用／Agent／動態／最近（UI 測試的 `segment` 索引跟著改）；共用任務列表⇄看板（`TaskBoardView`，`@AppStorage("taskInboxLayout")`，fixture 啟動時清掉）；Agent 看板（`AgentBoardView`，啟用≠在線、心跳有才顯示）；協作動態（`CollaborationStreamModel`，通訊中心沒 API 所以只寫「尚未開放」，動態來自最近 12 個任務的 `task_detail`）；交接詳情（`HandoffViews.swift`，沒附資料就明說，目前存檔點標「不是交接當時的」）；任務存檔點（`TaskCheckpointViews.swift`、HubKit `CheckpointDiff`，沒有歷史欄位就只顯示最新）；工作區版本分支線（`SnapshotSections.swift` 的 `RevisionTimeline`，只依 `parent_revision`，HubKit `CheckpointLineage`）；設定的核准要求（`PermissionRequestViews.swift`，唯讀、沒有核准鍵，欄位不存在＝伺服器沒提供）；記憶面板分組＋滑動封存、圖譜關聯篩選與來源。沒有新增任何後端呼叫
- 0.6.0（2026-12-15，AI Hub 上 Dot 交給 Claude Code 的五項任務）：**Agent Registry**（`HubKit/Models/AgentIdentity.swift`，全 App 共用；完整 ID 解析：第一段正好是品牌、其餘都是連線描述才算，`dot_cloud_oauth_read`＝Dot、`chatgpt_oauth_read`＝ChatGPT；Claude Chat／Claude Code／Duet 都顯示 Claude，client 留作稽核；不認得的顯示原 ID；Agent 管理依品牌分組可展開，只是畫面分組，ID／權限／期限不合併）；**官方標誌**在 Assets（Claude、ChatGPT＝OpenAI Blossom、Codex、Gemini、Cue、Antigravity；Muse＝Meta 的個人 AI 助理（使用者 2026-12-15 確認），標誌是官方頁分享圖裡的「M」去背；Dot 沿用原圖示；來源與授權條件在 `AIHub/README.md`，各家都要求事先許可、沒有取得）；**時間**一律 `AdaptiveTime`／`HubTimestampText`（剛剛／N 分鐘前／上午 h:mm／M 月 d 日／跨年加年份，每分鐘＋回前景更新）；時間軸讀 `recorded_at`／`event_type`／revision 摘要（`TaskEventKind`、`TaskTimeline`）；任務頁分頁列是 `TaskModeBar`（safeAreaBar，不在導覽列，四頁 ZStack 保留狀態，UI 測試用 `taskMode-*`）；工作區續作卡（`WorkspaceContinuation`，可複製、不含 token）與相關任務；工作區建立／改名／封存／還原／模式切換沒有 API，規格在 `AIHub/docs/WORKSPACE-2.0-BACKEND.md`。CI 模擬器優先 iPhone 17 Pro Max
- **Release 不准有假資料或假成功**：虛構資料只在 `AIHub/Debug/FixtureEnvironment.swift`、`FixtureMemories.swift`（整個 `#if DEBUG`），CI 檢查 Release 執行檔沒有 fixture 字串
- `Packages/HubKit`：純 Swift（模型、ISO 8601、API Client、Auth、版本比較），Linux 可跑 `swift test`；改邏輯先改這裡加測試。沒用 supabase-swift（不加第三方套件），Auth 直接打 REST
- token 只放 Keychain、ephemeral URLSession、不寫 log；401 刷新一次、403 不重試、不改用 Agent token
- iOS 26 起、**Swift 6 語言模式**（strict concurrency complete）；`com.eason3436.aihub`、顯示名稱 `AI Hub`

### HealthMi（只有 workflow）
第三方開源 App [ShawnDiego/HealthMi](https://github.com/ShawnDiego/HealthMi)（Apache-2.0，小米運動健康 → Apple 健康）。`healthmi.yml` clone 上游、xcodegen、ad-hoc 簽 HealthKit entitlement 後打包。手動觸發時可用 `ref` 指定上游版本。注意：SideStore 免費帳號會把 HealthKit entitlement 拿掉。

## 建置與發佈

- 專案檔都用 **XcodeGen**（各 App 資料夾裡的 `project.yml`），不要提交 `.xcodeproj`
- **沙盒裡沒有 Swift／Xcode，CI 就是編譯器**。改完 push，看 Actions 結果；失敗就讀 build log 修
- Runner：Recap、Screenshots、Ledger（含磁力特別版）、EnRecall、Sweep、DrivePlayer、Atmos、AI Hub、HealthMi 用 `xcode-27`（iOS 27 SDK）；Toolbox、LiveContainer 用 `macos-26`（Toolbox 會自動挑最新的 Xcode）
- 觸發：
  - `build.yml`（Toolbox）只忽略 `Screenshots/**`、`Ledger/**`、`LedgerMagnet/**`、`EnRecall/**`、`Sweep/**`、`DrivePlayer/**`、`Atmos/**`、`AIHub/**` 和它們的 workflow，其他改動在**每個分支的每次 push 都會跑**；只有 push 到 `main` 才更新 `latest` release
  - `recap.yml`、`ledger.yml`、`ledger-magnet.yml`、`enrecall.yml`、`sweep.yml`、`driveplayer.yml`、`atmos.yml`、`aihub.yml`：push 改到各自資料夾時跑，也可手動。`aihub.yml` 只有 main 才發佈 `aihub-latest`（2026-12-14 起：其他分支的建置曾把使用者在裝的版本蓋回舊版），分支的 IPA 在 Actions artifact `AIHub-ipa`
  - `screenshots.yml`：只能手動
  - `livecontainer.yml`、`healthmi.yml`：改到 workflow 本身（或 `LiveContainer/**`）時跑，也可手動並指定上游 ref
  - GitHub 的 push 事件偶爾沒觸發，用 workflow_dispatch 手動跑；macOS job 偶爾沒拿到 runner 被取消，重跑即可
- Recap、Screenshots、Ledger、EnRecall、Sweep、AI Hub 的 workflow 會在模擬器跑單元測試（AI Hub 另跑 UI 測試、截圖放 artifact `aihub-screenshots`）

## 給使用者 IPA 的規則

每次編譯完，**一律附 GitHub Releases 下載連結**：
`https://github.com/Eason3436/toolbox/releases/download/<tag>/<檔名>.ipa`（上面表格那幾條），並說明目前是哪個 commit／版本。

## 限制與慣例

- **SideStore 免費 Apple ID**：同時最多 3 個 App、每 7 天 10 個 App ID（每個 extension 也算一個）、7 天要重簽。新增 extension 前要想清楚
- SideStore 不接受非 ASCII 的 App 名稱，`CFBundleName`／`CFBundleDisplayName` 要用英文（例如 Toolbox，不是工具箱）
- 不能用 CloudKit、HealthKit 等需要付費帳號的權限
- **SwiftData 不要用預設的 `default.store`**（`.modelContainer(for:)`、沒給 url 的 `ModelConfiguration`）：預設會放進 App Group，在 LiveContainer 裡就是 LC 的 App Group，所有 App 共用同一個檔案，輪流打開會互相把資料表遷移掉（2026-11-18 EnRecall、Sweep 因此掉資料）。一律用 `ModelConfiguration(schema:url:)` 指到 App 自己 Application Support 裡、有 App 名稱的檔案（見 `EnRecall/EnRecall/App/AppDatabase.swift`）
- **使用者不付費 API**（包括 Claude API）。可以用 Apple 裝置端模型（Foundation Models）、Gemini 免費額度、Groq 免費額度。例外：EnRecall 的助理是使用者 2026-11-23 自己要求改用 Claude API 的
- 盡量用 Apple 原生框架，不加第三方套件（例外要先問使用者，例如 PulsoIcon）
- App 圖示用 Icon Composer 格式（`AppIcon.icon`，Liquid Glass）
- 使用者喜歡 Apple 原生、HIG 風格的介面，不要「AI 感」。**Apple HIG 是所有原生 App 的最高設計規範**；動介面前先讀 `apple-design` Skill（見上方「Agent Skills」）
- 動畫要有目的（回饋、引導、維持空間脈絡），時間要短，而且可以中斷（用 SwiftUI 的 spring／`withAnimation`，不要用固定延遲串動畫）
- 方向用 leading／trailing，不要用 left／right；有方向性的圖示（返回、播放進度、箭頭）要能在 RTL 語系鏡像。數字、金額、日期與時間軸用 `formatted()`／`FormatStyle` 依語系處理，不要手動拼字串
- 觸覺回饋用系統的 `sensoryFeedback`／`UIFeedbackGenerator`（success、warning、error、selection、impact），要跟視覺事件同步，不要過度使用
- Bundle ID 前綴 `com.eason3436.`

## AI Hub 共同記憶（2026-12-14 起取代 Notion AI記憶庫）

這個 repo 裡是使用者本人的 iOS App（GitHub 帳號是哥哥的，但這個 repo 的 Claude Code 工作算使用者本人的；AI Hub 記憶 `rules.claude_scope` 也這樣記）。使用者會在 Claude、Claude Code、ChatGPT、Dot、Muse、Cue、Duet 之間切換，大家透過 **AI Hub（MCP 伺服器 `AI_Hub_V2`）** 共用記憶與任務。AI Hub 是唯一權威來源。

**Notion「AI記憶庫」已停用**：不要再讀它當記憶、不要再寫進度或交接進去（包括「iOS App 開發」頁的「目前進度」和「AI 傳話區」），也不要刪它（留作歷史備份）。AI Hub 的記憶比 Notion 新時以 AI Hub 為準，不要拿 Notion 舊資料蓋掉。Notion 的上課筆記、學校資料等其他用途不受影響。

### 開始工作前
1. `heartbeat` 確認 AI Hub 連得上（工具還在連線就用 ToolSearch 搜 `AI_Hub` 等它）。
2. `search_memory` 讀共用規則（`rules.*`）、偏好（`profile.*`），再搜這次要改的 App（`project.toolbox`、`project.recap`、`project.lexi`、`project.ledger`、`project.atmos`、`project.driveplay`、`project.photo_cleaner`…）。記憶是摘要，版本、合併狀態要以 repo 為準。
3. `list_tasks` 看有沒有同一件事的任務、有沒有別的 AI 正在做（`assigned_agent`＋`lease_until` 還沒過期）。有就讀它的 checkpoint 接著做，不要重做；沒有就 `create_task` 建一個。
4. 做之前 `claim_task` 拿租約（20 分鐘，`lease_token`＋`revision` 每次更新都要帶最新的；revision 衝突就重讀再做）。

### dedupe_key（同一件事永遠同一個 key）
- App 開發：`ai-hub:collab:ios:<app>:<主題>`，例如 `ai-hub:collab:ios:recap:transcript-correction`。`<app>` 用 toolbox／screenshots／recap／ledger／ledger-magnet／livecontainer／lexi／sweep／driveplayer／atmos／healthmi
- 跨 App 或設定類：`ai-hub:collab:claude-code:<主題>`
- 不要用日期、AI 名稱或隨機值當 key

### 工作中（自動同步）
以下事件發生就更新 AI Hub（`update_task` 的 checkpoint；有適合長期保存的變更時更新 `project.<app>` 記憶）：
- 使用者新增／修改偏好、要求、長期規則
- 功能完成、版本更新、bug 修好、技術決策、規劃
- commit／push、CI 結果、發佈 release
- 發現 bug、技術限制、待解決問題
- 工作完成、暫停、失敗、需要別的 AI 接手（`handoff_task`）

`update_task` 的 status 只收 `running`、`waiting`（等使用者處理；`waiting` 的任務 `claim_task` 會回 task unavailable，經本人確認後重新排回才能再認領，不要因此另建重複的任務）、`completed`，其他值回 Invalid status。checkpoint 是**整份取代**，每次都要帶上之前的內容。格式：
```
{
  "category": "ios-app",
  "summary": "目前狀態一兩句",
  "updated_at_taipei": "YYYY-MM-DD HH:mm",
  "agent": "Claude Code",
  "app": "Recap", "version": "1.7.1",
  "branch": "…", "commit": "…",
  "completed_steps": [...], "test_results": [...],
  "decisions": [...], "open_issues": [...],
  "resources": [{"title": "…", "url": "…"}],
  "next_steps": [...]
}
```
- 寫入前先 `search_memory`／`list_tasks`，同主題更新既有的，不重複建立
- 需要上網設定、Supabase、建 API 等別的 AI 才能做的事（以前寫在 AI 傳話區給 Muse 的那些）：建任務、寫清楚到不用再問，再 `handoff_task`
- 發佈的檔案、PR、release 用 `register_artifact` 登記在任務上

### 記憶命名
- 標題：簡短繁中，保留必要英文專案名，約 15 字內；不放分類、日期、AI 名稱、識別碼
- `memory_key` 穩定唯一，沿用既有的（`project.<app>`、`rules.<主題>`、`profile.<主題>`），不因改標題而換
- 關聯類型：`related`（主題相關）、`references`（引用來源）、`continues`（進度延續）、`supersedes`（新決策取代舊的）；只建有意義的

### Claude 的 AI Hub 應用層操作
- 只處理已確認屬於本人的資料。共用帳號的已授權連線可讀寫本人的 shared、personal、private 記憶及工作區，不限專案。身分不明先詢問，私人內容不得放入共用任務、公開 repo 或其他人的對話。
- 先用 `search_memory`、`get_memory` 查原始項目。新增用 `save_memory` 與穩定 key，既有項目用 `update_memory` 搭配 memory_id 和 expected_revision。保留原來源，版本衝突時重讀合併。標題和標籤用 `rename_memory`、`set_memory_tags`，關聯用 `list_memory_links`、`link_memory`、`unlink_memory`。需要復原先查 `list_memory_versions`，再用 `restore_memory` 另存新版。用 `archive_memory`、`unarchive_memory` 封存及復原，不永久刪除。
- 續作用 `find_workspace`、`resume_workspace`，多個候選先問。需要新工作區才用 `create_workspace`。遵守 `get_continuity_policy`，manual 須使用者明確同意，變更模式用 `set_workspace_sync`。`save_checkpoint` 帶最新 expected_revision、唯一 request_key 及完整 draft、requirements、sources、summary、next_steps。只有相同重試沿用同一 key。`list_workspace_versions` 查看歷史，`restore_workspace` 還原成新版本。
- 共用任務遵守租約與 revision。只有經本人確認的 waiting 共用任務可用 `requeue_task` 重新排回。文件同步 `sync_document` 限獲授權來源和正確時間戳。`update_learning_state` 須有同科有效課堂證據，更新時核對 expected_updated_at。
- 敏感或破壞性變更先取得本人同意，工具要求時才傳 confirmed=true，遵守客戶端核准。保留驗證與來源限制，不改後端管理權限或排程。工具不可用時依下方同步失敗規則處理。

### 同步失敗
- AI Hub 連不上或沒權限時**不要退回寫 Notion**
- 雲端容器是暫時的，容器裡的檔案都不算可靠儲存。可恢復的進度優先寫進 AI Hub 任務 checkpoint（記憶寫不進去、但任務還能寫時就寫任務）
- AI Hub 完全連不上時，在回覆最後列出「未同步到 AI Hub」的完整內容（日期、台北時間、App、版本、branch／commit、完成事項、測試、問題、下一步），讓使用者或下一個 AI 補寫。連回來後先 `list_tasks`／`search_memory` 確認最新 revision 再寫，避免重複
- 沒有拿到成功的工具回應前，不能說「已同步」

### 身分與安全
- Claude 帳號是使用者和哥哥共用：只有確定是使用者本人的工作才同步。這個 repo 的工作算本人的；一般聊天、不確定是誰的工作先問。哥哥的資料、專案、私人對話不寫進 AI Hub
- 不寫 API 金鑰、密碼、OAuth token、驗證碼、金額、健康資料等機密進 AI Hub，也不 commit 進 repo（repo 是公開的，個人姓名等資料也不要放）
- 維持 shared／personal／private 的區分

### 結束工作前
- 一定要更新一次任務 checkpoint（含台北時間、Claude Code、版本、完成事項、測試結果、未解決問題、下一步、branch／commit）；做完 `update_task` 設 `completed`，要別人接手就 `handoff_task`

### 其他規則
- 這個 GitHub 帳號是哥哥的，只動這個 repo，不要碰其他 repo
- 刪除或無法復原的操作要先問使用者
