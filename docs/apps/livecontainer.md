# LiveContainer 捷徑版（`LiveContainer/`）

> 改這個 App 前先讀這份；共用規則（工作流程、品質檢查、限制）在根目錄 `AGENTS.md`。
> 內容是 2026-12-17 從 `CLAUDE.md` 原文搬來的，之後這個 App 的現況只更新這裡。

- 原始碼：`LiveContainer/`
- Workflow：`.github/workflows/livecontainer.yml`

## 現況與決定

[LiveContainer](https://github.com/LiveContainer/LiveContainer)（AGPL-3.0）的修改版。使用者把自己的 App 裝在 LiveContainer 裡跑，但裝在裡面的 App 的捷徑動作系統看不到，所以在 LiveContainer 自己的 App Intents 延伸功能加了動作：開啟裡面的 App、傳資料到 App 收件匣、記帳：從通知記帳／快速記一筆。背景動作把 JSON 放到 `<guest home>/Library/LCShortcutInbox/`，Ledger 回到前景時讀取（`Ledger/Ledger/Services/LiveContainerInbox.swift`）。另加「App 更新」：比對 GitHub release asset 的 `updated_at`，一鍵更新上面這些 App。另加即時動態：裡面的 App 用通用格式 `LCLiveActivityAttributes` 開即時動態，由 `LiveContainer/LiveActivityWidget/`（CI 另外用 XcodeGen 編、複製進 PlugIns）畫在動態島。欄位只能加、而且都要是 optional（新舊副本互通），加了要同步 Recap、Toolbox、Atmos 的副本和 `LiveContainer/README.md` 的欄位表。
- 新檔案放 `overlay/`（複製進上游），修改用 `patches/*.patch`（git apply）；上游 commit 釘在 `9108ae6`，可用 workflow_dispatch 輸入換
- 上游缺的翻譯放 `strings/<語言>.json`，CI 用 `scripts/merge_strings.py` 合併進 `Localizable.xcstrings`（不要用 patch 改那個 3 萬行的檔案）
- Bundle ID 跟官方一樣（`com.kdt.livecontainer`），會覆蓋原本的；安裝時要選「保留 App 延伸功能」
- 細節見 `LiveContainer/README.md`
