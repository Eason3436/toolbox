# 0005. 各 App 是獨立專案，不建共用模組（補記）

- 狀態：已採用（2026-12-17 補記既有做法）
- 日期：2026-12-17
- 範圍：所有 App

## 背景

repo 一開始每個 App 在自己的分支，2026-11-08 起全部合併進 `main`，各自一個資料夾。App 之間有不少相似的程式（SwiftData 容器、鑰匙圈、LiveContainer 橋接、更新日誌頁、配色主題），但沒有共用模組。重複程式碼的比例很低（審計 0.81%），主要的大量重複是 Ledger 和刻意整包複製出來的 LedgerMagnet。

## 決定

- 每個 App 維持獨立的 XcodeGen 專案、獨立 workflow、獨立發佈，**不建跨 App 的 Swift 套件**。
- 要寫跟別的 App 一樣的東西時，照那個 App 的做法和命名寫（`docs/architecture.md`「已經有的實作」），不要發明第二種做法。
- 規定要原封不動複製的檔案（`LCLiveActivityAttributes.swift`、`LCWidgetSnapshot.swift`）維持複製，CI 比對是否一致。
- 可以測試的純邏輯放在 App 自己的純 Swift 套件（FootprintCore、Core、AtmosCore、HubKit）。

## 考慮過的其他做法

- **跨 App 的共用套件**：一個改動會影響所有 App 的建置和發佈；App 的 Swift 語言模式不同（5 和 6）、最低 iOS 不同（18～27），共用程式要遷就最舊的設定；SideStore 側載時每個 App 也是分開的。現在重複的量不值得這個代價。

## 影響

- 修一個 App 的 bug 時，相似的程式可能在別的 App 也有同樣的問題：用 `git grep` 找，問使用者要不要一起修。
- 重複程式碼的檢查（jscpd）對新的跨 App 重複只發警告，不擋。
- 如果之後有三個以上的 App 需要同一段**經常改動**的邏輯，再寫新的 ADR 重新評估。
