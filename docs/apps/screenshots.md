# Screenshots 截圖腦（`Screenshots/`）

> 改這個 App 前先讀這份；共用規則（工作流程、品質檢查、限制）在根目錄 `AGENTS.md`。
> 內容是 2026-12-17 從 `CLAUDE.md` 原文搬來的，之後這個 App 的現況只更新這裡。

- 原始碼：`Screenshots/`
- Workflow：`.github/workflows/screenshots.yml`

## 現況與決定

AI 截圖管理（對標 Pixel Screenshots），完全離線：PhotoKit 同步截圖 → Vision OCR + Foundation Models（圖片輸入）分析標題與分類 → 搜尋、自然語言問答（附來源截圖）、收藏集自動規則、Share Extension、App Intents。
- iOS 27、Swift 6、SwiftData；target：App + `ShareExtension`（`com.eason3436.screenshots.share`）+ 單元測試
- App Group 透過 SideStore 的 `ALTAppGroups` 取得；CI 用 ad-hoc 簽名嵌入 entitlements
- 6 個階段都完成（2026-11-03）。`Screenshots/README.md` 有逐階段檔案表與驗收步驟
- Workflow 只能手動觸發（workflow_dispatch）
