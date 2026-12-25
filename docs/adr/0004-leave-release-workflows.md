# 0004. 這次不改既有的發佈 workflow

- 狀態：發佈分支與套件版本的部分已取代（見 0012），其餘仍採用
- 日期：2026-12-17
- 範圍：`.github/workflows/` 裡除了 `quality.yml` 以外的 12 個 workflow

## 背景

審計發現既有 workflow 有幾個問題（細節在 `docs/quality/tech-debt.md`）：

- 10 個 workflow 在任何分支 push 都會更新 `*-latest` release（只有 `build.yml`、`aihub.yml` 限 main）。
- 6 個 workflow 的單元測試 `continue-on-error: true`，測試失敗也會發佈。
- 全部是 `permissions: contents: write`；`healthmi.yml`、`livecontainer.yml` 把 workflow_dispatch 的輸入直接放進 `run`（zizmor 的 template-injection）。
- 第三方相依（`Jakubantalik/Libraries.dev`）釘在 `main` 分支，建置結果不能重現。

這些 workflow 是使用者拿 IPA 的正式部署流程。改錯了，使用者手機上的 App 就更新不到或被蓋成錯的版本。

## 決定

- 這次治理**不改任何既有的 workflow**，只新增 `quality.yml`（只讀、不發佈）。
- 問題記在 `docs/quality/tech-debt.md`，附建議作法；每一項要改時先問使用者，一次改一個 workflow，改完確認那個 App 的 release 正常。
- 新寫的 workflow 照新規則（`quality.py check` 的 W701–W705）：寫 `permissions`、第三方 action 釘 commit SHA、不用 `pull_request_target`、輸入不直接放進 `run`。

## 考慮過的其他做法

- **一次修好全部 workflow**：風險集中，出問題時很難知道是哪一個改動造成的。
- **把品質檢查加進各 App 的 workflow**：會讓 macOS 的建置更慢，也會跟發佈流程綁在一起。

## 影響

- 在分支上改 Recap、Ledger 等 App 時，push 仍會更新 `*-latest`（`AGENTS.md`「建置與發佈」有提醒）。
- 舊 workflow 的 zizmor 問題不會讓 CI 失敗（只檢查新增或修改的行）；改到那些行時才會被要求修好。
