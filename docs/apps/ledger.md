# Ledger 記帳（`Ledger/`）

> 改這個 App 前先讀這份；共用規則（工作流程、品質檢查、限制）在根目錄 `AGENTS.md`。
> 內容是 2026-12-17 從 `CLAUDE.md` 原文搬來的，之後這個 App 的現況只更新這裡。

- 原始碼：`Ledger/`
- Workflow：`.github/workflows/ledger.yml`（**任何分支 push 都會發佈**）；功能分支用不發佈的 `.github/workflows/ledger-check.yml`（ADR 0012）
- 更新日誌：`Ledger/Ledger/Views/Settings/ChangelogView.swift`（每次更新加一筆，同步改 `project.yml` 的 `MARKETING_VERSION`）

## 現況與決定

原生 SwiftUI 記帳 App，參考 Cashew 的設計，Liquid Glass。
- 分頁：首頁／明細（列表⇄月曆）／分析／規劃／資產，加浮動 ＋（記一筆、一句話記帳、拍發票、選照片記帳）
- 捷徑 App Intent「從通知記帳」：iOS 27 捷徑的「通知」自動化把銀行通知交給 App，Foundation Models 解析商家／金額／分類（失敗退回正規式）；另有「快速記一筆」、「更新資產報價」
- 資產：Yahoo Finance 報價（台股 2330 → .TW/.TWO）＋匯率；帳單（含自動扣款、收入帳單）
- 掃發票（Vision OCR，只存文字不存照片）、MapKit 商家卡片／分店比對、AI 自動分類、Cashew `.sql` 備份匯入、iCloud Drive 資料夾同步（`記帳同步.json`，只合併新增；SideStore 簽名用不了 CloudKit）
- 記一筆鍵盤的「記下」用 DistortionWavesKit（MIT，SPM `Jakubantalik/Libraries.dev` main 分支，使用者 2026-11-11 要求加的）：表單有 UIKit 元件，先拍快照當波浪前一頁（`Views/Components/SaveWave.swift`）
- 主題色可選（12 組配色＋自訂）；圖示用 PulsoIcon（ISC），**只 vendor 用到的約 99 個**在 `Ledger/Ledger/Vendor`，整包加進來會讓編譯超過 20 分鐘
- 使用者偏好：介面安靜、少「AI」字眼、要圖表不要長文字、Tab bar 用原生的
- iOS 27、Swift 5、SwiftData；`com.eason3436.ledger`
- CI 注意：長的 tuple／三元運算鏈會讓 Swift 型別檢查逾時，拆成有型別的 helper
- 更新日誌：`Ledger/Ledger/Views/Settings/ChangelogView.swift`（設定 → 版本）。每次更新加一筆並同步改 `Ledger/project.yml` 的 `MARKETING_VERSION`：大改版動第一碼、新功能動第二碼、只有修正動第三碼

## 文件掃描與匯入（1.19.0，`Ledger/Ledger/DocumentProcessing/`）

使用者 2026-12-25 要的「文件數據化」動畫，記一筆、批次發票、檔案匯入共用。

| 資料夾 | 內容 |
|---|---|
| `Scan/` | 動畫引擎。`ScanMotion` 是唯一的時間軸，掃描線、遮罩、字元都只讀它算出的 `progress`；`DocumentScanAssets` 在背景把文件、字元矩陣、掃描線畫成快取圖，`DocumentScanRenderer` 每幀只合成 |
| `Views/` | `DocumentProcessingView`（共用面板）、`ExtractionTransitionView`（欄位從 OCR 位置浮出）、`RowAssemblyView`（字元排成交易列）、匯入預覽 |
| `Import/` | CSV → `StatementParser`（認欄位名稱）→ `ImportPlanner`（配對、分類、去重、轉帳）→ 預覽 → `ImportCommitter`（全部成功才寫入） |
| 根目錄 | `DocumentProcessingViewModel`（狀態機、取消、只寫一次）、`DocumentParser`（叫既有服務，不寫入） |

- **寫入規則**：辨識和匯入都要使用者按「記下」「匯入」「填入」才寫進帳本。取消會換 `runID`，晚回來的結果不採用。
- **支援的格式**：發票與付款截圖（一張一筆）、CSV（UTF-8、UTF-16、Big5）、Ledger JSON 備份、Cashew `.sql`。Excel、PDF、一張截圖裡有很多筆交易**還不支援**，畫面會直接說；要加就在 `DocumentSource.Kind` 和 `DocumentParser` 加 case。
- **轉帳**：儲值到電子支付、繳信用卡改成轉帳，不算支出；找不到對應帳戶時預設不匯入，請使用者確認。只有金額剛好一樣時只提醒、不合併。
- **隱私**：全部在 iPhone 上處理，照片只在表單開著時留在記憶體，匯入檔的暫存副本關閉畫面就刪；不寫日誌。字元矩陣是固定種子的亂數，跟文件內容無關。
- 純邏輯（`Scan/ScanMotion`、`CharacterMatrix`、`Import/`）只用 Foundation，可以在 Linux 用 `swift test` 驗證。
- **還沒驗收（2026-12-25 使用者要求停止測試）**：最後一次完整編譯過的是 `3f9458a`；之後改了縮圖（`DocumentThumbnail`）、＋ 選單開表單的方式（`LedgerApp` 的 `AddRequest`）和測試，沒有再編譯。模擬器操作流程沒有成功跑完過，動畫沒有在畫面上或實機看過。合併前先手動觸發 `ledger-check.yml`。
- 交易詳情頁的 `EntryDetailView.importReceipt` 沒有任何按鈕會呼叫（匯入發票在編輯表單裡），這次沒動。
