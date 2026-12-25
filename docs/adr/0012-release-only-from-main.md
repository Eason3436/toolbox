# 0012. 正式 release 只從 main 發佈，套件釘 commit

- 狀態：已採用（使用者 2026-12-25 同意）
- 日期：2026-12-25
- 範圍：`.github/workflows/` 裡 10 個發佈用 workflow；`EnRecall`、`Ledger`、`LedgerMagnet`、`Recap` 的 `project.yml`。取代 0004 的這兩部分

## 背景

- 10 個 workflow 在任何分支 push 都會重建 `*-latest`。LiveContainer 的「App 更新」只看檔案時間，所以還沒審查的程式一鍵就會裝到使用者手機上。
- `Jakubantalik/Libraries.dev` 釘在 `main` 分支，上游一改（或帳號被入侵），下一次建置就把新程式編進 App。

## 決定

- 發佈步驟一律加 `if: github.ref == 'refs/heads/main'`，手動執行也一樣。分支的 IPA 從 Actions artifact 拿；`livecontainer.yml` 原本沒有 IPA artifact，補上。
- `ledger-latest`（1.18.1）、`atmos-latest`（2.0.0）目前是從還沒合併的分支發佈的，`main` 比較舊。`ledger.yml`、`atmos.yml` 多一步比對：`main` 沒有包含目前發佈的 commit 就不自動發佈，避免蓋回舊版；手動執行可以強制用 `main` 的版本。
- `Libraries.dev` 釘在 `d25a1ec`（2026-12-21）：Ledger 1.18.1 用這個 commit 編譯成功。更新時先看兩個 commit 之間 `ports/ios` 的 diff 再換。

## 考慮過的其他做法

- **LiveContainer 更新時比對雜湊**：雜湊跟 IPA 都來自同一個 GitHub release，能改 IPA 的人也能改雜湊，擋不住這個問題。
- **`Libraries.dev` 用版本號**：上游的版本 tag 早於根目錄的 `Package.swift`，SwiftPM 用不了。
- **10 個 workflow 都加防降版比對**：其他 App 發佈的 commit 都已經在 `main`，不需要。

## 影響

- 使用者要試還沒合併的版本時，給 Actions artifact 的連結（要登入 GitHub，下載的是 zip）。
- 已經存在的舊分支帶著舊 workflow，push 仍會發佈，要先合併 `main`。
- Ledger、Atmos 的分支合併後，拿掉防降版那一步（TD-22）。合併要用 merge commit；squash 之後舊 commit 不在 `main` 裡，要手動執行一次。
