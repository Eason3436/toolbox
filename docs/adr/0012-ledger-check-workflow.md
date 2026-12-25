# 0012. Ledger 用不發佈的 workflow 驗證功能分支

- 狀態：已採用
- 日期：2026-12-25
- 範圍：`.github/workflows/ledger-check.yml`、`Ledger/project.yml`（`LedgerCheck` scheme、`LedgerUITests`）

## 背景
`ledger.yml` 在任何分支 push `Ledger/` 都會重建 `ledger-latest`（TD-02）。沙盒沒有 Xcode，不 push 就無法編譯；使用者又要求這次不能發布版本。改 `ledger.yml` 屬於正式部署流程，要先問使用者。

## 決定
- 新增 `ledger-check.yml`：只有 `contents: read`，編譯、單元測試、在 iPhone 模擬器操作（淺色、深色）並錄影（機型不限，有 iPhone 17 Pro Max 就優先用），結果放 artifact，不碰 release。手動觸發時選 `build`（預設）只編譯並把 IPA 放 artifact，選 `full` 才跑測試和錄影。
- 功能分支改 `Ledger/` 的 commit 加 `[skip ci]`，再手動觸發這個 workflow。`ledger.yml` 不改。
- UI 測試只放在 `LedgerCheck` scheme；`ledger.yml` 用的 `Ledger` scheme 不變。
- UI 測試用環境變數 `LEDGER_UITEST_PHOTO`、`LEDGER_UITEST_FILE` 給虛構的照片和帳單，只存在 Debug 版本（`UITestSupport.swift`）。

## 考慮過的其他做法
- 在 `ledger.yml` 的發佈步驟加 `if: github.ref == 'refs/heads/main'`：最乾淨，也能解掉 TD-02，但要使用者同意。同意後 `[skip ci]` 就可以拿掉。
- 直接 push 讓它發佈：違反使用者這次的要求，也會蓋掉使用者正在用的 1.18.1。

## 影響
- `[skip ci]` 的 commit 也不會自動跑 Quality；PR 合併前要有一個不帶 `[skip ci]`、沒改 `Ledger/` 的 commit 讓 Quality 跑完。
- 只能用 `xcode-27` runner：2026-12-25 試過 `macos-26`（Xcode 26.6），既有的 `AccountsView` 編不過。`xcode-27` 常等 15 分鐘拿不到機器就被取消，重新觸發即可。
- 新 workflow 要先在分支上被 push 觸發過一次（只跑跳過的 job），之後才能手動觸發。
