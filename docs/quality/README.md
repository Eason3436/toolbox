# 品質檢查

所有 AI 和人用同一套指令檢查。原則：**只擋新的技術債**，舊程式的問題記在基準和技術債清單，慢慢修（`docs/adr/0002-diff-based-quality-gate.md`）。工具的選擇見 `docs/adr/0003-quality-tooling.md`。

## 指令

```sh
# PR 前一定要跑：跟 main 的 merge base 比，只檢查新增或修改的行（含還沒 commit 的檔案）
python3 scripts/quality/quality.py check
python3 scripts/quality/quality.py check --base origin/main   # 指定比較基準
python3 scripts/quality/quality.py check --no-tools           # 只跑內建規則（不用外部工具）
python3 scripts/quality/quality.py check --require-tools      # 少工具也算錯誤（CI 的行為）

# 看外部工具有沒有裝（--require：少一個或跑不起來就回傳 1）
python3 scripts/quality/quality.py tools
python3 scripts/quality/quality.py tools --require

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

比較基準（`--base`）找不到（例如 force push 後舊 commit 不見了、全 0 的 SHA）時直接失敗，不會變成「沒有東西要比」而通過。

## 規則

等級：**錯誤**會讓 CI 失敗；**警告**出現在 PR 上，要嘛修、要嘛在 PR 說明寫原因。只檢查新增或修改的行，除非另外註明。

| 代號 | 等級 | 檢查什麼 | 怎麼處理 |
|---|---|---|---|
| Q101 | 錯誤 | 合併衝突標記 | 解決衝突 |
| Q102 | 錯誤 | 行尾空白（`.md`、`.patch` 不檢查） | 刪掉 |
| Q103 | 錯誤 | Swift、YAML、Python、TOML 用 Tab 縮排 | 用空白（Swift 4 格、YAML 2 格，見 `.editorconfig`） |
| Q104 | 警告 | 檔案結尾沒有換行 | 補一個換行 |
| Q105 | 警告 | 改了品質檢查本身（`scripts/quality/`、`quality.yml`、各工具的設定檔） | 人工審查：確認沒有放寬規則、略過檢查或換掉工具來源 |
| R201 | 錯誤 | 提交 `.xcodeproj`、`.xcworkspace`、`xcuserdata`、`build/`、`Payload/`、`.ipa`、`.DS_Store`（新增、修改、改名成這些都算） | 移除；專案檔用 XcodeGen 產生 |
| R202 | 警告 | 新檔案超過 2 MB | 確認真的要進 repo |
| R203 | 錯誤 | `Secrets.xcconfig`、`.p12`、`.mobileprovision`、`.pem`、`.key`、`.env`（新增、修改、改名成這些都算） | 移除；機密放鑰匙圈或 Actions Secrets |
| SW301 | 錯誤 | 非測試程式的 `try!` | `do`／`try?`＋處理錯誤 |
| SW302 | 警告 | `as!`（包括在行尾的） | `as?`＋處理失敗 |
| SW303 | 警告 | 強制解包 `!`（swift-format） | `guard let`／`if let`／預設值 |
| SW304 | 錯誤 | 隱式解包型別 `Type!`（swift-format） | 一般 optional |
| SW305 | 錯誤 | SwiftData 用預設位置：`.modelContainer(for:)`（`inMemory: true` 除外）、`ModelContainer(for:)` 沒給 `configurations:`、`ModelConfiguration` 沒給 `url:` 也不是 `isStoredInMemoryOnly: true`。跨好幾行的呼叫改到其中一行就整個檢查 | `ModelConfiguration(schema:url:)`（`docs/adr/0006-swiftdata-store-location.md`） |
| SW306 | 警告 | `@unchecked Sendable`、`nonisolated(unsafe)` 前一行沒有註解說明 | 寫為什麼安全（哪個鎖、哪個 queue 保護） |
| SW307 | 警告 | 非測試程式的 `DispatchQueue`、`Task.sleep(nanoseconds:)`、`.foregroundColor(`、`print(` | 用 Swift Concurrency、`Task.sleep(for:)`、`.foregroundStyle(`、`Logger` |
| SW308 | 錯誤／警告 | EnRecall 畫面程式（`Features/`、`DesignSystem/`，`Theme.swift` 除外）有 hex 色碼、`Color.white`、`Color.black` 是錯誤；Recap `Views/`（`Theme.swift` 除外）是警告 | 用 `Color.er.*`／`Theme.*`（`docs/design-system.md`） |
| SW309 | 警告 | 新檔案超過 500 行，或檔案這次超過 800 行 | 考慮拆開；不要為了這條規則拆既有的大檔 |
| D401 | 錯誤 | `project.yml`（`url:`、`github:`）／`Package.swift`（包括跨行的 `.package(url:)`）新增第三方套件，但這次的 `docs/adr/` 改動沒提到它的 `owner/repo`（網址的 `.git`、結尾 `/`、`git@` 寫法會先統一） | 先問使用者，再寫 ADR |
| D402 | 警告 | 套件釘在分支（`branch:`） | 用版本號或 commit |
| D403 | 錯誤 | `CFBundleName`／`CFBundleDisplayName`／`PRODUCT_NAME` 不是 ASCII | 用英文名稱（SideStore 限制） |
| D404 | 警告 | 改了最低 iOS、`SWIFT_VERSION`、`SWIFT_STRICT_CONCURRENCY`、Bundle ID | 要使用者同意 |
| D405 | 警告 | 新增 app-extension target | SideStore 每 7 天 10 個 App ID，要使用者同意 |
| C501 | 錯誤 | 規定要一模一樣的副本不一致（整個檔案比對；刪掉或改名其中一份也算） | 全部副本一起改（`docs/architecture.md`） |
| V601 | 警告 | 改了某個 App 的程式，但沒改它的更新日誌或 `MARKETING_VERSION` | 有使用者看得到的改變就加一筆 |
| W701 | 錯誤 | workflow 用 `pull_request_target` | 用 `pull_request`（Fork PR 不能拿到 secrets） |
| W702 | 錯誤 | 新 workflow 沒在最上層宣告 `permissions` | 預設 `contents: read`，需要的 job 再給 write |
| W703 | 錯誤 | 第三方 action 沒釘 commit SHA（`actions/*`、`github/*` 可以用 tag） | `uses: owner/repo@<40 字元 SHA> # vX.Y.Z` |
| W704 | 錯誤 | actionlint（設定 `.github/actionlint.yaml`）：跟 base 的版本比，只報這次新出現的問題，包括沒改的行因為這次的改動壞掉（例如改了 job id，別的 job 的 `needs:` 找不到） | 照訊息修 |
| W705 | 警告／錯誤 | zizmor（設定 `.github/zizmor.yml`）；High 的 template-injection、dangerous-triggers 是錯誤 | 輸入先放 `env:` 再用 `"$VAR"`；權限最小化；checkout 加 `persist-credentials: false` |
| PY801 | 錯誤 | ruff（設定 `ruff.toml`）：跟 base 的版本比，只報這次新出現的問題（例如刪掉的函式還有人呼叫） | 照訊息修 |
| DOC901 | 警告 | Markdown 裡用反引號寫的檔案路徑不存在；這次刪掉或改名的檔案，所有文件（沒改的也算）還提到它也會報 | 改成正確路徑；東西刪了就更新文件 |
| DOC902 | 錯誤／警告 | `AGENTS.md`、`CLAUDE.md`、`GEMINI.md` 超過 24,000 bytes 是錯誤（Antigravity 單檔只讀 24,000 bytes，是目前最嚴的），超過 22,000 bytes 是警告（檢查整個檔案，`docs/adr/0001-agents-md-single-source.md`） | 精簡文字，App 細節移到 `docs/apps/` |
| DUP951 | 警告 | 新增或修改的 Swift 跟既有程式重複 10 行以上（jscpd；同步副本、Ledger↔LedgerMagnet 不算） | 先看能不能用既有實作 |
| SEC991 | 錯誤 | 疑似機密（gitleaks，設定 `.gitleaks.toml`；看這個分支所有新 commit） | 真的是機密：移除並**換掉那把金鑰**（推上 GitHub 就當作外洩）；測試假資料：加進 allowlist |
| TOOL998 | 錯誤 | 外部工具跑失敗，那項檢查沒有完成：結束碼不對、沒產生報告、報告讀不懂、設定檔壞掉、Swift 語法錯誤 | 看訊息修好設定或程式；不能當作「沒有問題」 |
| TOOL999 | 提示（CI 是錯誤） | 外部工具沒裝，那項檢查被略過 | 見「安裝工具」；`--require-tools`（GitHub Actions 上自動打開）時是錯誤 |

### 例外

確定要例外時，在**同一行或上一行**寫：

```swift
// quality-ignore: SW301 預覽用的 in-memory container 失敗就該當掉
```

- 規則代號＋原因，原因必填；沒寫原因的不算數，而且會在訊息後面註明。原因從註解結尾（`*/`、`-->`）切掉，只有結尾符號不算原因。
- 一次可以寫多個代號，用逗號分開：`quality-ignore: SW302, SW303 <原因>`。
- 例外會列在報告和 Step Summary 的「quality-ignore 略過的項目」（位置、規則、原因，不顯示那行程式，避免把機密印出來），審查時看得到。
- **不能略過的規則**：Q101、Q105、R201、R203、C501、D401、W701、W702、W703、DOC902、SEC991、TOOL998、TOOL999。寫了也照樣報，訊息後面註明「這條規則不能用 quality-ignore 略過」。gitleaks 的測試假資料改加進 `.gitleaks.toml` 的 allowlist。

## 安裝工具

`quality.py check` 在本機不需要外部工具也能跑（只跑內建規則，缺的工具列為提示）。要完整檢查，用 CI 同一支腳本裝到任一個資料夾：

```sh
bash scripts/quality/install_tools.sh ~/.cache/quality-tools
export QUALITY_TOOLS_DIR="$HOME/.cache/quality-tools/bin:$HOME/.cache/quality-tools/swift/usr/bin"
python3 scripts/quality/quality.py tools --require
```

| 工具 | 版本 | 來源與驗證（`scripts/quality/install_tools.sh`） |
|---|---|---|
| swift-format | 6.4.4 | swift.org 官方 Linux 工具鏈（ubuntu24.04），比對固定的 SHA-256（2026-12-18 用 swift.org 公布的「Swift 6.x Release Signing Key」驗過 PGP 簽章），只解出 swift-format 和它的程式庫；macOS 用 Xcode 內建的 |
| jscpd | 4.3.0 | `npm ci --ignore-scripts`，照 `scripts/quality/jscpd/package-lock.json` 的版本與 integrity 安裝，不跑任何 lifecycle script |
| gitleaks | 8.28.0 | `go install` 固定 tag，模組由 Go checksum database（`sum.golang.org`）驗證 |
| actionlint | 1.7.7 | 同上 |
| zizmor | 1.33.1 | `pip --require-hashes --only-binary :all:`，雜湊在 `scripts/quality/requirements-tools.txt` |
| ruff | 0.16.9 | 同上 |

要升級工具：改 `install_tools.sh`／`requirements-tools.txt`／`jscpd/package.json`（`npm install --package-lock-only --ignore-scripts` 重產 lockfile）並更新雜湊，PR 會出現 Q105，要人工確認來源。

找工具的順序：環境變數 `QUALITY_TOOLS_DIR`（可以放好幾個資料夾，用 `:` 分隔）→ `/opt/swift/usr/bin` → `scripts/quality/jscpd/` 底下 `npm ci` 裝的 node_modules/.bin → `PATH`。`quality.py tools` 會列出找到的路徑。

## CI（`.github/workflows/quality.yml`）

| 觸發 | 做什麼 |
|---|---|
| `pull_request`（包含 Fork） | 裝工具＋`quality.py tools --require`＋單元測試＋`quality.py check --require-tools --base <PR 的 base>`，結果是 PR 上的註解和 Summary |
| `push`（任何分支） | 一樣，跟 `origin/main` 的分岔點比；push 到 main 時跟上一個 commit（`github.event.before`）比，拿不到就失敗 |
| 每週一排程、手動 | 全 repo 審計，跟 `docs/quality/baseline.json` 比較，報告在 Summary 和 artifact |

### Fork PR 的安全

- 用 `pull_request`，**不用** `pull_request_target`：Fork 來的程式碼在沒有 secrets、只讀 token 的環境跑。
- 最上層 `permissions: contents: read`，job 不要求更多權限；不發佈、不寫 release、不留言。
- `actions/checkout` 設 `persist-credentials: false`，PR 的程式碼拿不到 git 憑證。
- 只有 `actions/*` 的官方 action；工具用固定版本、驗證過來源才安裝（見「安裝工具」），npm 不跑 lifecycle script。
- 工具沒裝、跑失敗或報告讀不懂都會讓 CI 失敗（TOOL998、TOOL999），不會在沒檢查的情況下通過。
- 改到品質檢查本身（規則、測試、工具版本、設定）會出現 Q105 警告和 Summary 最上面的提醒：這種 PR 要人工看過，不能只看 CI 綠燈。
- 各 App 的建置 workflow 不會因為 Fork PR 而發佈：大多只在 push 時跑；`recap.yml` 另外在改到 `Recap/` 的 PR 跑測試與建置，但發佈步驟有 `if: github.event_name != 'pull_request'`。需要在 macOS 編譯 Fork 的改動時，由維護者看過程式碼後推到自己的分支再跑。

## 持續維護

- **每週**：看 `quality.yml` 排程的 Summary。變差的項目開 AI Hub 任務（`ai-hub:collab:claude-code:quality-<主題>`）或寫進 `docs/quality/tech-debt.md`。
- **修掉一批技術債後**：`python3 scripts/quality/quality.py audit --write` 更新基準，跟修改一起 commit；`tech-debt.md` 把那項移到「已處理」。
- **每月**（或大改版後）：看 `tech-debt.md` 的優先度還對不對；看 `docs/apps/`、`architecture.md`、`api-contracts.md` 有沒有過時（審計的「文件裡不存在的路徑」一節會列出線索）。
- 改規則：改 `scripts/quality/check.py`＋測試＋這份的規則表；影響範圍大的寫 ADR。
