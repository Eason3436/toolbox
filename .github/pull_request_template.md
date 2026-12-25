## 做了什麼

<!-- 一兩句：改了哪個 App、使用者看得到什麼改變。修 bug 的話寫根本原因。 -->

## 搜尋過的既有實作

<!-- 必填：搜尋了什麼（git grep 的關鍵字、看過的檔案），找到什麼，為什麼用了它或沒有用它。 -->

## 分支與合併

- [ ] 從最新 `main` 建立獨立分支，確認沒有與既有 PR 重複或衝突
- [ ] 改到 workflow 時，確認分支 push／CI 不會更新正式 Release（ADR 0012）
- [ ] 最新提交的必要 CI 與審查均通過；未達合併條件則不合併

## 檢查

- [ ] `python3 scripts/quality/quality.py check` 沒有錯誤（警告已處理或在下面說明）
- [ ] 改到的 App 的 workflow 編譯通過（沙盒沒有 Xcode，看 Actions）
- [ ] 測試：
- [ ] 介面改動附淺色、深色截圖（沒有介面改動就刪掉這行）

## 影響與相容性

- [ ] 資料格式、UserDefaults／鑰匙圈的鍵、跟後端或 LiveContainer 的契約：沒改／只加不改（`docs/api-contracts.md`）
- [ ] 沒有加第三方套件、沒改 Swift 語言模式／最低 iOS／Bundle ID／extension（有的話寫在這裡，並附使用者同意和 ADR）
- [ ] 沒有金鑰、後端網址、個人資料（repo 是公開的）

## 文件

- [ ] `docs/apps/<app>.md`、更新日誌、`MARKETING_VERSION`
- [ ] ADR（重大決定）／`docs/quality/tech-debt.md`（這次不修的問題）

## 警告與例外說明

<!-- quality.py 的警告沒修的原因、quality-ignore 的原因。沒有就寫「無」。 -->

<!-- 審查清單：docs/quality/review-checklist.md -->
