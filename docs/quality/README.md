# 品質檢查

所有 AI 和人用同一套指令檢查。原則：**只擋新的技術債**，舊程式的問題記在基準和技術債清單，慢慢修（`docs/adr/0002-diff-based-quality-gate.md`）。工具的選擇見 `docs/adr/0003-quality-tooling.md`。

## 指令

```sh
# PR 前一定要跑：跟 main 的 merge base 比，只檢查新增或修改的行（含還沒 commit 的檔案）
python3 scripts/quality/quality.py check
python3 scripts/quality/quality.py check --base origin/main   # 指定比較基準
python3 scripts/quality/quality.py check --no-tools           # 只跑內建規則（不用外部工具）

# 看外部工具有沒有裝
python3 scripts/quality/quality.py tools

# 全 repo 審計（不擋，只報告）
python3 scripts/quality/quality.py audit                                     # 印出 Markdown 報告
python3 scripts/quality/quality.py audit --compare docs/quality/baseline.json # 跟基準比，列出變好／變差
python3 scripts/quality/quality.py audit --write                             # 更新 docs/quality/baseline.{json,md}

# 品質工具自己的測試
python3 -m unittest discover -s scripts/quality/tests

# 純 Swift 套件（Linux 也能跑）
swift test --package-path Packages/FootprintCore
swift test --package-path DrivePlayer/Packages/Core
swift test --package-path Atmos/Packages/AtmosCore
swift test --package-path AIHub/Packages/HubKit
```

結束碼：有錯誤（error）是 1，只有警告（warning）是 0。`--github` 會輸出 GitHub Actions 的註解並寫 Step Summary（CI 用）。

## 規則

等級：**錯誤**會讓 CI 失敗；**警告**出現在 PR 上，要嘛修、要嘛在 PR 說明寫原因。只檢查新增或修改的行，除非另外註明。

| 代號 | 等級 | 檢查什麼 | 怎麼處理 |
|---|---|---|---|
| Q101 | 錯誤 | 合併衝突標記 | 解決衝突 |
| Q102 | 錯誤 | 行尾空白（`.md`、`.patch` 不檢查） | 刪掉 |
| Q103 | 錯誤 | Swift、YAML、Python、TOML 用 Tab 縮排 | 用空白（Swift 4 格、YAML 2 格，見 `.editorconfig`） |
| Q104 | 警告 | 檔案結尾沒有換行 | 補一個換行 |
| R201 | 錯誤 | 提交 `.xcodeproj`、`.xcworkspace`、`xcuserdata`、`build/`、`Payload/`、`.ipa`、`.DS_Store` | 移除；專案檔用 XcodeGen 產生 |
| R202 | 警告 | 新檔案超過 2 MB | 確認真的要進 repo |
| R203 | 錯誤 | `Secrets.xcconfig`、`.p12`、`.mobileprovision`、`.pem`、`.key`、`.env` | 移除；機密放鑰匙圈或 Actions Secrets |
| SW301 | 錯誤 | 非測試程式的 `try!` | `do`／`try?`＋處理錯誤 |
| SW302 | 警告 | `as!` | `as?`＋處理失敗 |
| SW303 | 警告 | 強制解包 `!`（swift-format） | `guard let`／`if let`／預設值 |
| SW304 | 錯誤 | 隱式解包型別 `Type!`（swift-format） | 一般 optional |
| SW305 | 錯誤 | SwiftData 用預設位置：`.modelContainer(for:)`、沒給 `url:`（也不是 in-memory）的 `ModelConfiguration` | `ModelConfiguration(schema:url:)`（`docs/adr/0006-swiftdata-store-location.md`） |
| SW306 | 警告 | `@unchecked Sendable`、`nonisolated(unsafe)` 前一行沒有註解說明 | 寫為什麼安全（哪個鎖、哪個 queue 保護） |
| SW307 | 警告 | 非測試程式的 `DispatchQueue`、`Task.sleep(nanoseconds:)`、`.foregroundColor(`、`print(` | 用 Swift Concurrency、`Task.sleep(for:)`、`.foregroundStyle(`、`Logger` |
| SW308 | 錯誤／警告 | EnRecall 畫面程式（`Features/`、`DesignSystem/`，`Theme.swift` 除外）有 hex 色碼、`Color.white`、`Color.black` 是錯誤；Recap `Views/`（`Theme.swift` 除外）是警告 | 用 `Color.er.*`／`Theme.*`（`docs/design-system.md`） |
| SW309 | 警告 | 新檔案超過 500 行，或檔案這次超過 800 行 | 考慮拆開；不要為了這條規則拆既有的大檔 |
| D401 | 錯誤 | `project.yml`／`Package.swift` 新增第三方套件，但這次的 `docs/adr/` 改動沒提到它的 `owner/repo` | 先問使用者，再寫 ADR |
| D402 | 警告 | 套件釘在分支（`branch:`） | 用版本號或 commit |
| D403 | 錯誤 | `CFBundleName`／`CFBundleDisplayName`／`PRODUCT_NAME` 不是 ASCII | 用英文名稱（SideStore 限制） |
| D404 | 警告 | 改了最低 iOS、`SWIFT_VERSION`、`SWIFT_STRICT_CONCURRENCY`、Bundle ID | 要使用者同意 |
| D405 | 警告 | 新增 app-extension target | SideStore 每 7 天 10 個 App ID，要使用者同意 |
| C501 | 錯誤 | 規定要一模一樣的副本不一致（整個檔案比對） | 全部副本一起改（`docs/architecture.md`） |
| V601 | 警告 | 改了某個 App 的程式，但沒改它的更新日誌或 `MARKETING_VERSION` | 有使用者看得到的改變就加一筆 |
| W701 | 錯誤 | workflow 用 `pull_request_target` | 用 `pull_request`（Fork PR 不能拿到 secrets） |
| W702 | 錯誤 | 新 workflow 沒在最上層宣告 `permissions` | 預設 `contents: read`，需要的 job 再給 write |
| W703 | 錯誤 | 第三方 action 沒釘 commit SHA（`actions/*`、`github/*` 可以用 tag） | `uses: owner/repo@<40 字元 SHA> # vX.Y.Z` |
| W704 | 錯誤 | actionlint（設定 `.github/actionlint.yaml`） | 照訊息修 |
| W705 | 警告／錯誤 | zizmor（設定 `.github/zizmor.yml`）；High 的 template-injection、dangerous-triggers 是錯誤 | 輸入先放 `env:` 再用 `"$VAR"`；權限最小化；checkout 加 `persist-credentials: false` |
| PY801 | 錯誤 | ruff（設定 `ruff.toml`） | 照訊息修 |
| DOC901 | 警告 | Markdown 裡用反引號寫的檔案路徑不存在 | 改成正確路徑；東西刪了就更新文件 |
| DOC902 | 錯誤 | `AGENTS.md` 超過 32 KiB（檢查整個檔案） | App 細節移到 `docs/apps/` |
| DUP951 | 警告 | 新增或修改的 Swift 跟既有程式重複 10 行以上（jscpd；同步副本、Ledger↔LedgerMagnet 不算） | 先看能不能用既有實作 |
| SEC991 | 錯誤 | 疑似機密（gitleaks，設定 `.gitleaks.toml`；看這個分支所有新 commit） | 真的是機密：移除並**換掉那把金鑰**（推上 GitHub 就當作外洩）；測試假資料：加進 allowlist |
| TOOL999 | 提示 | 外部工具沒裝，那項檢查被略過 | 見「安裝工具」；CI 都有 |

### 例外

確定要例外時，在**同一行或上一行**寫：

```swift
// quality-ignore: SW301 預覽用的 in-memory container 失敗就該當掉
```

- 規則代號＋原因，原因必填；沒寫原因的不算數，而且會在訊息後面註明。
- 一次可以寫多個代號，用逗號分開：`quality-ignore: SW302, SW303 <原因>`。
- 例外會出現在報告的「略過」數字裡，審查時看得到。不要用例外蓋掉錯誤等級的資安規則（R203、SEC991、W701）。

## 安裝工具

`quality.py check` 不需要任何外部工具也能跑（只跑內建規則）。要完整檢查：

| 工具 | 版本（CI 用的） | 安裝 |
|---|---|---|
| swift-format | Swift 6 工具鏈內建 | macOS：Xcode；Linux：swift.org 的工具鏈解到 `/opt/swift` |
| jscpd | 4.3.0 | `npm install -g jscpd@4.3.0` |
| gitleaks | 8.28.0 | `go install github.com/zricethezav/gitleaks/v8@v8.28.0` 或 Homebrew |
| actionlint | 1.7.7 | `go install github.com/rhysd/actionlint/cmd/actionlint@v1.7.7` 或 Homebrew |
| zizmor | 1.33.1 | `pip install zizmor==1.33.1` |
| ruff | 0.16.9 | `pip install ruff==0.16.9` |

找工具的順序：`PATH` → 環境變數 `QUALITY_TOOLS_DIR`（可以放好幾個資料夾，用 `:` 分隔）→ `/opt/swift/usr/bin`。`quality.py tools` 會列出找到的路徑。

## CI（`.github/workflows/quality.yml`）

| 觸發 | 做什麼 |
|---|---|
| `pull_request`（包含 Fork） | 單元測試＋`quality.py check --base <PR 的 base>`，結果是 PR 上的註解和 Summary |
| `push`（任何分支） | 一樣，跟 main 的 merge base 比（push 到 main 時跟上一個 commit 比） |
| 每週一排程、手動 | 全 repo 審計，跟 `docs/quality/baseline.json` 比較，報告在 Summary 和 artifact |

### Fork PR 的安全

- 用 `pull_request`，**不用** `pull_request_target`：Fork 來的程式碼在沒有 secrets、只讀 token 的環境跑。
- 最上層 `permissions: contents: read`，job 不要求更多權限；不發佈、不寫 release、不留言。
- `actions/checkout` 設 `persist-credentials: false`，PR 的程式碼拿不到 git 憑證。
- 只有 `actions/*` 的官方 action；工具用固定版本從套件庫安裝。
- 各 App 的建置 workflow 不會因為 Fork PR 而發佈（它們只在 push 時跑）。需要在 macOS 編譯 Fork 的改動時，由維護者看過程式碼後把它推到自己的分支再跑。

## 持續維護

- **每週**：看 `quality.yml` 排程的 Summary。變差的項目開 AI Hub 任務（`ai-hub:collab:claude-code:quality-<主題>`）或寫進 `docs/quality/tech-debt.md`。
- **修掉一批技術債後**：`python3 scripts/quality/quality.py audit --write` 更新基準，跟修改一起 commit；`tech-debt.md` 把那項移到「已處理」。
- **每月**（或大改版後）：看 `tech-debt.md` 的優先度還對不對；看 `docs/apps/`、`architecture.md`、`api-contracts.md` 有沒有過時（審計的「文件裡不存在的路徑」一節會列出線索）。
- 改規則：改 `scripts/quality/check.py`＋測試＋這份的規則表；影響範圍大的寫 ADR。
