# Code Review 清單

審查 PR 時（人或 AI）照這份看。`quality.py check` 已經自動擋的不用再人工找，這裡是工具看不出來的事。每一項不適用就跳過；有問題就在 PR 留言，寫清楚是哪個檔案哪一行、為什麼、建議怎麼改。

## 範圍與重複

- [ ] PR 只做說明裡寫的事；沒有順手重構、改名、格式化範圍外的檔案
- [ ] PR 說明寫了「搜尋過什麼、為什麼沒有重用」；沒有重寫一份 repo 裡已經有的東西（`docs/architecture.md`「已經有的實作」）
- [ ] 沒有為了「將來可能」加的抽象（protocol、泛型、設定開關、跨 App 套件）
- [ ] 修 bug 的 PR 有寫根本原因，修的是原因，不是用延遲、重試、特例把症狀蓋掉
- [ ] 修 Ledger 的 bug 時，有說明 LedgerMagnet 要不要一起修（TD-07）

## 正確性

- [ ] 邊界情況：空資料、沒網路、權限被拒、背景被系統暫停、在 LiveContainer 裡跑
- [ ] 錯誤有處理、有告訴使用者（不是吞掉）；沒有新的 `try!`、`as!`、強制解包（例外要有 quality-ignore 原因）
- [ ] 並行：UI 狀態在 MainActor；`@unchecked Sendable`、`nonisolated(unsafe)` 有寫原因而且說得通
- [ ] 改了純 Swift 套件的邏輯有加測試；App 有測試的改動也有加或更新測試

## 資料與相容性

- [ ] SwiftData 模型的改動能開舊的 store；有指定 `url:`
- [ ] UserDefaults、鑰匙圈的鍵名沒改；JSON、App Group、LC 收件匣、後端欄位只加不改（`docs/api-contracts.md`）
- [ ] `LCLiveActivityAttributes`／`LCWidgetSnapshot` 的副本全部一起改、新欄位是 optional、README 欄位表有更新
- [ ] 沒有改到正式部署（Supabase、Edge Function、資料表）；需要後端配合的有建 AI Hub 任務

## 安全與隱私（repo 是公開的）

- [ ] 程式、測試資料、文件、commit 訊息、PR 內文沒有金鑰、token、專案 ref、後端網址、個人資料
- [ ] 使用者輸入的 Key 存鑰匙圈；送到外部服務的資料是必要的最小範圍（例如 Recap 只送課堂、不送音檔）
- [ ] 新增或修改的 workflow：最小權限、第三方 action 釘 SHA、沒有 `pull_request_target`、輸入沒有直接放進 `run`

## 專案限制

- [ ] 沒有加第三方套件；有加的話使用者同意過、有 ADR
- [ ] 沒改 Swift 語言模式、最低 iOS、Bundle ID；沒新增 extension（有的話使用者同意過）
- [ ] App 名稱是 ASCII；沒用 CloudKit、HealthKit 等付費帳號權限
- [ ] 沒用付費 API（EnRecall 助理、Recap 的 Claude 供應者是例外）

## 介面（改畫面時，先讀 `apple-design`、`swiftui-pro`）

- [ ] 照 HIG：原生元件、SF Symbols、系統字型＋Dynamic Type、Liquid Glass 只在控制層（`docs/design-system.md`）
- [ ] 顏色用 App 的配色檔；淺色、深色都看過（附截圖）；有規定 `#Preview` 的 App 有加
- [ ] Dynamic Type 放大不截斷、VoiceOver 標籤、點擊區域夠大、不只靠顏色
- [ ] leading／trailing、方向性圖示可鏡像；數字和日期用 `formatted()`
- [ ] 動畫短、可中斷；觸覺回饋跟事件同步、不過度
- [ ] 文案是繁體中文台灣用語、全形標點、不囉嗦

## 文件與發佈

- [ ] `docs/apps/<app>.md` 的現況有更新；有使用者看得到的改變就有更新日誌＋`MARKETING_VERSION`
- [ ] 重大決定有 ADR；這次不修的問題寫進 `docs/quality/tech-debt.md`
- [ ] CI：`quality.yml` 通過；改到的 App 的 workflow 編譯（和測試）通過。注意那些 App 在分支 push 就會更新 `*-latest`（TD-02）
- [ ] AI Hub 任務的 checkpoint 有更新，PR 有用 `register_artifact` 登記
