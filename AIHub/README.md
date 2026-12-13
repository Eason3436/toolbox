# AI Hub（iOS）

AI Hub 後端的原生 iOS 管理介面。依使用者的「AI Hub for iOS 原生應用程式開發規格書 v1.0」（2026-12-13）開發，目前做完 **Phase 1A**。

- iOS 26 起、Swift 6 語言模式（strict concurrency complete）、SwiftUI＋Liquid Glass
- Bundle ID `com.eason3436.aihub`，主畫面名稱 `AI Hub`
- 沒有第三方套件：Supabase Auth 直接打 REST（URLSession），沒有用 supabase-swift（見下方「跟規格書不同的地方」）
- repo 是公開的：**專案網址、publishable key 都不在 repo 裡**，由 CI 從 Actions Secrets 寫進 `Config/Secrets.xcconfig`（gitignore）

## 目前狀態（2026-12-13）

| 項目 | 狀態 |
|---|---|
| 專案、設計系統、五個分頁＋登入頁 | 已完成，CI 編譯 |
| 資料模型（overview、workspace 詳情、快照） | 已完成，依規格書 §5 的欄位；寬鬆解碼、nullable、未知狀態都有測試 |
| API Client（重試、401 刷新一次、403 不重試、取消、回應上限） | 已完成，用假 transport 測試 |
| 登入（email＋密碼，Supabase Auth REST） | 程式完成；**沒有用真實帳號驗證過** |
| 原生管理 API `ai-hub-ios` | **尚未部署**。App 預設不送請求，畫面顯示「原生管理 API 尚未部署」 |
| 已部署的 V1 `ai-hub-control-center` | 只允許本機網頁 Origin，原生 App 會 403。App 不呼叫、不偽造 Origin；設定成這個名字會被拒絕 |

所以 Phase 1A 的 IPA 登入後**不會有任何真實資料**：每個分頁都顯示「原生管理 API 尚未部署」。這是刻意的，不拿假資料冒充連線結果。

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
    DesignSystem/            HubTheme（間距、圓角、狀態色、Agent 圖示、台北時間）、HubComponents
    Features/                Login、Overview、Workspaces（列表、詳情、版本比較）、Memories、Tasks、Settings
    Debug/FixtureEnvironment.swift   只在 DEBUG：UI 測試的虛構資料
  AIHubTests/                App 層狀態測試（HubStore、WorkspaceDetailModel、SessionStore、Keychain）
  AIHubUITests/              五個分頁、詳情、比較、深色、大字、登入、未部署、403；截圖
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
| `AIHUB_NATIVE_FUNCTION`（variable） | 原生管理 API 名稱。`ai-hub-ios` 部署並通過安全測試前**不要設**；App 裡不能設定這一項 |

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
- 任何真實 API 呼叫：`ai-hub-ios` 還沒部署，回應格式只照規格書 §5，沒有跟伺服器實際比對過
- 實機（只有 CI 模擬器測試）；VoiceOver、Reduce Transparency 只靠程式檢查和截圖

## Phase 1B（尚未開始，需要使用者同意）

建議的原生 API：Edge Function `ai-hub-ios`，接受 `Authorization: Bearer <使用者 access token>`＋`apikey`，不檢查 Origin；只回傳該使用者看得到的資料（同 V1 的 overview／workspace 兩個 action、同樣的欄位）。部署前要有安全測試：沒有 token、過期 token、別人的 workspace_id、Agent token 都要被拒絕。部署後把 `AIHUB_NATIVE_FUNCTION` 設成 `ai-hub-ios`。

## 測試

- `cd Packages/HubKit && swift test`（Linux／macOS 都可以；沙盒有 /opt/swift）
- CI `aihub.yml`：core-tests（Linux）、build（Release IPA → `aihub-latest`）、tests（模擬器單元測試＋UI 測試，截圖在 artifact `aihub-screenshots`）
- UI 測試的啟動參數（只在 DEBUG 有效）：`-AIHubUITestFixtures`、`-AIHubFixtureDark`、`-AIHubFixtureSignedOut`、`-AIHubFixtureScenario notDeployed|forbidden|empty`
