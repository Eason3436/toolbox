# 0007. Impeccable Skill 連同上游腳本一起收進 repo

- 狀態：已採用
- 日期：2026-12-18
- 範圍：`.agents/skills/impeccable/`、`.claude/skills/impeccable`、`.gitignore`、`AGENTS.md`、`.agents/README.md`

## 背景

使用者要求在 repo 安裝 Impeccable（`pbakaus/impeccable`，Apache-2.0）當專案層級的設計審查 Skill，讓 Claude Code、Codex、Antigravity 共用。之前的三個 Skill（apple-design、swiftui-pro、de-ai-ui）只收文字，上游腳本一律不收。Impeccable 不一樣：SKILL.md 每次開工都要先跑 `scripts/impeccable context`，detector（`detect`）、`audit`、截圖也都靠同一支啟動器呼叫一個 Rust 寫的引擎執行檔。只收文字的話，Skill 會一直走「Launcher unavailable」的降級流程。

## 決定

- 收上游 release tag `skill-v4.13.19`（commit `6df22262fda8ad18dafced5b4f5ab5c77c5250e3`）裡 `.agents/skills/impeccable/` 的完整建置版，**包含 `scripts/`**，不改任何上游檔案，另附上游的 `LICENSE`、`NOTICE.md`。只有一份，Claude Code 用相對符號連結 `.claude/skills/impeccable -> ../../.agents/skills/impeccable`。
- **引擎執行檔不進 repo**：啟動器第一次執行時從 GitHub Releases 下載到 `~/.impeccable/bin/<版本>/`，下載前後都比對 `scripts/engine-checksums.txt` 裡固定的 SHA-256，對不上就拒絕。版本由 `scripts/VERSION` 釘住，升級 Skill 才會換引擎。Skill 旁的 scripts/bin 資料夾與 `.impeccable/` 的暫存檔加進 `.gitignore`。
- **不用上游的安裝程式**：不跑 `npx impeccable install`／`update`、`hooks on`，不裝每次編輯都會自動執行的 hook 和 subagent，不做全域安裝。
- 使用規則（觸發時機、跟 HIG 和其他 Skill 的優先順序、原生 App 的限制）寫在 `AGENTS.md`；來源、取了哪些檔案、腳本審查與實測結果寫在 `.agents/README.md`。

## 考慮過的其他做法

- **只收文字（跟前三個 Skill 一樣）**：最保守，但 Skill 的主要流程跑不起來，等於沒裝完整。
- **`npx impeccable install`**：官方建議的方式，但會改各工具的設定、裝 hook（每次編輯都在模型核准之外執行），還可能寫到全域資料夾，跟 `.agents/README.md`「不要全域安裝」的規則衝突。
- **git submodule＋`npx impeccable link`**：要 Node、會多一個 submodule，Windows 上的 checkout 更麻煩，收益不大。
- **把引擎執行檔也提交進 repo**：可以完全離線，但每個平台一個二進位檔、版本一升就要換，公開 repo 也不適合放大型執行檔；用固定 SHA-256 下載已經能確保拿到的是同一個檔案。

## 影響

- repo 多了約 2.4 MB 的上游檔案，其中有可執行的 shell／Windows 腳本與給瀏覽器用的 JavaScript。品質檢查把 `.agents/skills/` 當作 vendor，不會檢查它們的重複程式碼與文件路徑。
- 第一次用 Skill 會連 `github.com` 下載引擎；引擎平常會每天檢查新版，做新設計時會連 `impeccable.style`（telemetry 會先問使用者）。不能連網時 Skill 照上游的降級流程繼續。
- 對原生 App 它只是補充：HIG、`apple-design`、`swiftui-pro` 優先；detector、`live`、`generate` 只對網頁有用。
- 升級時照 `.agents/README.md` 的步驟：換到新的 `skill-v*` tag，看過 `scripts/` 與 `engine-checksums.txt` 的 diff 再整份覆蓋，更新表格裡的 tag、commit 與審查紀錄。
