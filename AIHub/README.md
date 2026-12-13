# AI Hub（iOS）

AI Hub 後端的原生 iOS 管理介面。依使用者的「AI Hub for iOS 原生應用程式開發規格書 v1.0」（2026-12-13）開發。Phase 1A 完成；0.2.0 起接上已部署的唯讀原生 API `ai-hub-ios`（總覽、工作區、任務、設定都是真實資料）。

- iOS 26 起、Swift 6 語言模式（strict concurrency complete）、SwiftUI＋Liquid Glass
- Bundle ID `com.eason3436.aihub`，主畫面名稱 `AI Hub`
- 沒有第三方套件：Supabase Auth 直接打 REST（URLSession），沒有用 supabase-swift（見下方「跟規格書不同的地方」）
- repo 是公開的：**專案網址、publishable key 都不在 repo 裡**：使用者在 App 登入頁輸入（Keychain），或選用 CI 從 Actions Secrets 寫進 `Config/Secrets.xcconfig`（gitignore）

## 目前狀態（2026-12-13）

| 項目 | 狀態 |
|---|---|
| 專案、設計系統、五個分頁＋登入頁 | 已完成，CI 編譯 |
| 資料模型（overview、workspace 詳情、快照） | 已完成，依規格書 §5 的欄位；寬鬆解碼、nullable、未知狀態都有測試 |
| API Client（重試、401 刷新一次、403 不重試、取消、回應上限） | 已完成，用假 transport 測試 |
| 登入（email＋密碼，Supabase Auth REST） | 程式完成；**還沒有用真實帳號在 iPhone 上驗證過** |
| 原生管理 API `ai-hub-ios` | **已部署**（使用者 2026-12-13 告知；V1、後端權限測試已過）。`POST /functions/v1/ai-hub-ios`，`Authorization: Bearer <使用者 access token>`＋`apikey`，body `{"action":"overview","args":{}}`／`{"action":"workspace","args":{"workspace_id":…}}`。沙盒實測：不帶 token 回 401 `{"error":"unauthorized"}`，不存在的函式名稱回 404 |
| 記憶正文、管理寫入 | 後端尚未開放；記憶頁只顯示總數，App 沒有任何寫入功能 |
| 已部署的 V1 `ai-hub-control-center` | 只允許本機網頁 Origin，原生 App 會 403。App 不呼叫、不偽造 Origin；設定成這個名字會被拒絕 |

## 連線行為（0.2.0）

- 讀取中：照真正版面的骨架（只有色塊、沒有文字或數字），一道光掃過；「減少動態效果」時靜止
- 重新整理：每個分頁右上角的更新鍵、下拉更新，一定送出新請求；完成時成功／失敗各有觸覺回饋
- 自動重試：429、5xx、逾時在 client 內退避重試（最多 3 次，可取消）；網路恢復時自動再讀一次；回到前景超過 60 秒也會更新
- 手動重試：錯誤畫面與「無法更新」提示列都有「重試」；有舊資料時保留舊資料並標示上次更新時間
- Token：快過期（剩 60 秒）先刷新；伺服器回 401 刷新一次再送；同時多個請求只刷新一次（actor）
- 登入逾期：刷新失敗或刷新後仍 401 → 清掉 Keychain 的 session 與畫面資料，回登入頁說明「登入已逾期」，email 先帶好
- 403：顯示「沒有權限」（不當成空資料），提供「重試」和「重新登入」，不自動重試、不改用 Agent token
- 格式不符：200 但不是 overview（例如錯誤物件）會顯示「資料格式不符」＋欄位路徑，不會顯示成全部是 0；結果包在 `{"data": …}` 裡也讀得到
- 設定頁「連線狀態」的「管理 API」看最近一次請求的結果：已連線／連線中／目前離線／錯誤原因

## 結構

```
AIHub/
  project.yml                XcodeGen（不提交 .xcodeproj）
  Config/App.xcconfig        後端設定的空值；CI 的 Secrets.xcconfig 覆蓋
  scripts/write_secrets.py   CI 寫 Secrets.xcconfig（拒絕 secret／service_role key、拒絕 V1）
  Packages/HubKit/           純 Swift（Linux 可跑 swift test）
    Models/                  OverviewResponse、WorkspaceSummary、HubTask、HubAgent、TestGrant、
                             ContinuityPreferences、WorkspaceDetail／Snapshot、AgentIdentity
    Networking/              HubConfiguration、HubAPIClient、HubAPIError、HTTPTransport、JSONValue
    Auth/                    AuthSession、GoTrueAuthClient、SessionManager（actor，合併刷新）
    Utilities/               HubDate（ISO 8601 含／不含小數秒）、RevisionDiff（逐段／逐句比較）
  AIHub/
    App/                     AIHubApp、AppEnvironment（依賴注入）、AppRootView（TabView）、AppRouter
    Core/                    SessionStore、KeychainSessionStorage、HubStore、Loadable、
                             ConnectivityMonitor、PrivacyShield
    DesignSystem/            HubTheme（間距、圓角、狀態色、Agent 圖示、台北時間）、HubComponents、HubSkeleton（讀取骨架）
    Features/                Login、Overview、Workspaces（列表、詳情、版本比較）、Memories、Tasks、Settings
    Debug/FixtureEnvironment.swift   只在 DEBUG：UI 測試的虛構資料
  AIHubTests/                App 層狀態測試（HubStore、WorkspaceDetailModel、SessionStore、Keychain）
  AIHubUITests/              五個分頁、詳情、比較、深色、大字、登入、後端設定、讀取骨架、錯誤後重試、登入逾期、403；截圖
```

## 設定

**在 App 裡輸入（主要方式，0.1.1 起）**：第一次打開，登入頁會出現「還沒設定 AI Hub 後端」→「輸入後端設定」：
- 專案網址：Supabase 的 Project URL（`https://xxxx.supabase.co`），也可以直接貼後台專案頁網址
- Publishable key：後台 Project Settings → API Keys 的 `sb_publishable_…`（或舊的 anon key）。secret／service_role key 會被擋
- 按「檢查並儲存」會先打 `GET /auth/v1/settings`（只帶 apikey，不登入、不讀資料），確認網址和 key 對得上、有開 email 登入，成功才存進 Keychain（`com.eason3436.aihub.backend`），App 用新設定重建
- 之後要改：登出後點登入頁下方的主機名稱；設定頁「連線狀態」會顯示目前的專案和來源

**編譯時內建（選用）**：

| Actions Secret／Variable | 用途 |
|---|---|
| `AIHUB_SUPABASE_HOST`（secret） | 專案主機名稱，例如 `xxxx.supabase.co`（不含 https://） |
| `AIHUB_SUPABASE_PUBLISHABLE_KEY`（secret） | publishable key。**不可以**是 secret／service_role key，CI 和 App 都會拒絕 |
| `AIHUB_NATIVE_FUNCTION`（variable） | 原生管理 API 名稱。不設＝`ai-hub-ios`（預設寫在 `HubConfiguration.nativeFunctionDefault`）；只有要接測試環境時才設；App 裡不能改這一項 |

App 裡輸入的優先。兩種都沒有時，登入頁只會請你輸入後端設定。

## 安全規則（實作對照）

- token 只存在 Keychain（`WhenUnlockedThisDeviceOnly`、不同步），不放 UserDefaults；資料只在記憶體
- URLSession 用 ephemeral（不寫 URLCache、不存 cookie）
- 不記 log：程式裡沒有 print／Logger 輸出 token、密碼或私人內容；錯誤訊息只留欄位路徑，伺服器訊息含 JWT／Bearer 字樣就丟掉
- 401 只刷新一次再重送；403 不重試、也不改用 Agent token；400 不自動重送
- 只有使用者點的 http／https 連結才打開；快照內容只當資料顯示
- 切到 App 切換器時蓋上不透明畫面（`PrivacyShield`）
- Release 沒有虛構資料：`FixtureEnvironment` 整個在 `#if DEBUG` 裡，CI 檢查 Release 執行檔沒有 fixture 字串

## 跟規格書不同的地方

- **沒有用 supabase-swift**：repo 的慣例是不加第三方套件（例外要先問使用者）。Auth 只用到密碼登入、刷新、登出三個 REST 端點，自己寫比較小。要改用官方 SDK 時只要換掉 `GoTrueAuthClient`（`AuthAPI` protocol）
- 登入方式先做 email＋密碼：規格書沒寫既有帳號用哪種登入，**需要確認**後端 Auth provider 的設定

## 尚未驗證

- 真實帳號登入（Auth provider、是否需要 email 確認、密碼登入有沒有開）
- 帶真實 token 的 `ai-hub-ios` 回應：這個環境沒有使用者的帳號，回應格式只照規格書 §5 寫解碼與測試，沒有跟伺服器實際回應比對過。格式不符時 App 會顯示「資料格式不符」和欄位路徑（不含資料內容），請把那行回報
- 伺服器撤銷 session 時回 401 還是 403（401 會自動刷新一次再回登入頁；403 會顯示「沒有權限」並提供重新登入）
- 實機（只有 CI 模擬器測試）；VoiceOver、Reduce Transparency 只靠程式檢查和截圖

## 測試

- `cd Packages/HubKit && swift test`（Linux／macOS 都可以；沙盒有 /opt/swift）
- CI `aihub.yml`：core-tests（Linux）、build（Release IPA → `aihub-latest`）、tests（模擬器單元測試＋UI 測試，截圖在 artifact `aihub-screenshots`）
- UI 測試的啟動參數（只在 DEBUG 有效）：`-AIHubUITestFixtures`、`-AIHubFixtureDark`、`-AIHubFixtureSignedOut`、`-AIHubFixtureScenario slow|flaky|expired|forbidden|empty|unconfigured`
