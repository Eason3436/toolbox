# 0003. 品質工具的選擇

- 狀態：已採用
- 日期：2026-12-17
- 範圍：`scripts/quality/`、`.swift-format`、`.gitleaks.toml`、`.github/actionlint.yaml`、`.github/zizmor.yml`、`ruff.toml`、`.editorconfig`、`.github/workflows/quality.yml`

## 背景

repo 的技術棧：Swift／SwiftUI（主體）、XcodeGen 的 YAML、GitHub Actions、幾個 Python 腳本、一個 Deno（TypeScript）Edge Function、Markdown 文件。沙盒和 Linux runner 都沒有 Xcode；macOS runner 很慢也很貴，各 App 的 workflow 已經在用。不想為了品質檢查給 App 加第三方套件。

## 決定

| 檢查 | 工具 | 為什麼 |
|---|---|---|
| 主程式（規則、diff、報告） | `scripts/quality/`，只用 Python 3.10 標準函式庫 | 沒有相依、本機和 CI 都能跑；有單元測試 |
| Swift lint | **swift-format**（Swift 6 工具鏈內建）只開 `NeverForceUnwrap`、`NeverUseForceTry`、`NeverUseImplicitlyUnwrappedOptionals` | Linux 上能跑、不用另外安裝；SwiftLint 在 Linux 要另外編譯，規則又跟 Skill 重疊 |
| Swift 格式 | **不強制**；`.swift-format` 只放基本設定，`.editorconfig` 統一縮排與換行 | 現有程式的格式差異上千筆（大量分號、單行多敘述），強制格式化等於改寫全部檔案 |
| 型別安全 | 各 App 的 Swift 語言模式（Swift 6 的 App 已開 complete）＋上面的 swift-format 規則＋自訂規則（`as!`、`@unchecked Sendable` 沒說明） | 編譯器本身就是型別檢查；不改任何 App 的語言模式 |
| 重複程式碼 | **jscpd** | 支援 Swift、跨語言、可以只報告新檔案相關的重複 |
| 無用程式碼 | 自訂審計（私有成員只出現一次、App 內沒被引用的型別） | Periphery 要 Xcode 索引，Linux 不能跑 |
| 依賴與耦合 | 自訂審計（資料夾之間的型別引用、循環依賴） | 不需要編譯 |
| 機密 | **gitleaks**＋自訂規則（Supabase 網址、JWT、新版 API key） | 公開 repo 最重要的檢查 |
| Workflow | **actionlint**＋**zizmor** | 語法錯誤＋安全問題（注入、權限、未釘版本） |
| Python | **ruff**（只開 E4、E7、E9、F、B） | 快、一個工具，只開抓 bug 的規則 |

- CI（`quality.yml`）在 ubuntu 跑，觸發 `pull_request`（不用 `pull_request_target`）、`permissions: contents: read`、不用 secrets、checkout 不留憑證，所以 Fork 來的 PR 也能安全地跑。
- 工具版本在 workflow 裡固定；沒裝的工具本機會跳過並提示，CI 全部都有。

## 考慮過的其他做法

- **SwiftLint**：規則多、社群大，但 Linux 要從原始碼編譯，GitHub Releases 的二進位檔在部分環境抓不到；大部分規則跟 `swiftui-pro` 重疊。之後真的需要再加。
- **在 macOS runner 跑 Xcode 的分析器**：慢、貴，各 App workflow 已經在編譯了。
- **Danger／Reviewdog**：要寫入 PR 的權限，Fork PR 用不了。

## 影響

- 新規則先寫進 `scripts/quality/check.py` 和測試，再更新 `docs/quality/README.md` 的規則表。
- Deno 的 TypeScript（`EnRecall/supabase/functions/`）目前只有機密掃描；要 lint 時再加 `deno lint`。
