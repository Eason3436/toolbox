# 0006. SwiftData 一定指定檔案位置（補記）

- 狀態：已採用（補記 2026-11-18 的決定）
- 日期：2026-12-17
- 範圍：所有用 SwiftData 的 App

## 背景

SwiftData 不給 `url:` 時，會把資料放在預設的 `default.store`；App 有 App Group 時，預設位置在 App Group 裡。使用者把 App 裝在 LiveContainer 裡跑，裡面的 App 看到的 App Group 是 LiveContainer 的，**所有 App 共用同一個 `default.store`**。輪流打開不同 App，各自用自己的 schema 開同一個檔案，會互相把資料表遷移掉。2026-11-18 EnRecall、Sweep 因此掉了資料。

## 決定

- 一律 `ModelConfiguration(schema:url:)`，指到 App 自己 Application Support（或 App 自己的 App Group 資料夾）裡、**檔名有 App 名稱**的檔案。範本：`EnRecall/EnRecall/App/AppDatabase.swift`（含從舊位置搬家）。
- 預覽和測試可以用 `isStoredInMemoryOnly: true`。
- `quality.py check` 的 SW305 擋新的 `.modelContainer(for:)` 和沒給 `url:` 的 `ModelConfiguration`。

## 考慮過的其他做法

- **給 `ModelConfiguration` 名字（`ModelConfiguration("Ledger", schema:)`）**：只改檔名，位置還是預設資料夾；Ledger 和 LedgerMagnet 用了同一個名字，在 LiveContainer 裡會共用同一個檔案。

## 影響

- Ledger、LedgerMagnet 還是舊寫法（`ModelConfiguration("Ledger", schema:)`），列為技術債 TD-01（最高優先）。搬移要寫資料遷移、在實機確認舊資料還在，必須使用者同意後再做，不能在其他任務裡順手改。
