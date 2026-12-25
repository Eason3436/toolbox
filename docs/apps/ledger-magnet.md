# Ledger 磁力特別版（`LedgerMagnet/`）

> 改這個 App 前先讀這份；共用規則（工作流程、品質檢查、限制）在根目錄 `AGENTS.md`。
> 內容是 2026-12-17 從 `CLAUDE.md` 原文搬來的，之後這個 App 的現況只更新這裡。

- 原始碼：`LedgerMagnet/`
- Workflow：`.github/workflows/ledger-magnet.yml`
- 更新日誌：`LedgerMagnet/Ledger/Views/Settings/ChangelogView.swift`（每次更新加一筆，同步改 `project.yml` 的 `MARKETING_VERSION`）

## 現況與決定

2026-11-13 從 `Ledger/`（1.16.1）整包複製出來的另一個 App：磁鐵靠近 iPhone 時，卡片、分類圖示、列表列、膠囊、按鈕被吸過去，拿開彈回。
- 用 iPhone 自己的磁力計（CoreMotion），扣掉地磁後估計磁鐵位置；四個邊的校正存在 UserDefaults。沒用 magnetkit（那是 React 網頁套件，iPhone 不能用）
- 程式在 `LedgerMagnet/Ledger/Magnet/`：`MagnetMath`（純數學、有單元測試）、`MagnetField`（感測器）、`Magnetic`（`.magnetic()` modifier、光暈）、`MagnetSettingsView`（設定 → 磁力、校正）
- Bundle ID `com.eason3436.ledger.magnet`、顯示名稱 Magnet；資料跟原本的記帳分開。原本 `Ledger/` 的修正不會自動同步過來
- `MARKETING_VERSION` 從 1.17.0 起算，更新日誌一樣在 `Views/Settings/ChangelogView.swift`
- 1.17.2（2026-12-25，跟 Ledger 1.17.1 一樣的修正）：Face ID 鎖定在 `App/AppLock.swift`：鎖定畫面放在自己的 `UIWindow`（`.alert` 之上），才蓋得住已經打開的 sheet；不要改回 RootView 的 overlay。進背景的通知一到就鎖，App 切換器的預覽也看不到金額。測試 `Tests/AppLockTests.swift`
