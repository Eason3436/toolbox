# AI Hub（iOS）

AI Hub 後端的原生 iOS 管理介面。依使用者的「AI Hub for iOS 原生應用程式開發規格書 v1.0」（2026-12-13）開發。Phase 1A 完成；0.2.0 起接上已部署的原生 API `ai-hub-ios`（總覽、工作區、任務、設定都是真實資料）；0.3.0 接上 V2 的 Agent 管理（`agents`／`agent_update`）；0.4.0 接上 V3 記憶管理、V4 Memory Graph、V5 共用任務中心；0.5.0 加上八個 Agent 協作元件（記憶圖譜、記憶面板、Agent 收件匣、Agent 看板、交接、存檔點、協作動態、核准要求），全部接現有 API，沒有 API 的部分唯讀或寫「尚未開放」；0.6.0 統一 Agent 身分（Registry＋官方標誌）、時間格式、時間軸、任務頁分頁列，加上工作區續作提示。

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
| Agent 管理（V2） | **已部署**（使用者 2026-12-13 告知）。`{"action":"agents","args":{}}` 回傳 agents、profiles、audit、max_renew_days；`{"action":"agent_update","args":{agent_id, enabled, profile, expected_config_version, renew_days?}}` 寫入，409＝版本衝突。App 0.3.0：設定 → Agent 管理 |
| 記憶管理（V3） | **已部署**（使用者 2026-12-13 告知；Notion 記憶庫已匯入，105 筆）。`memories`／`memory`／`memory_create`／`memory_update`／`memory_archive`／`memory_restore`。App 0.4.0：記憶分頁的 Library、詳情、編輯、版本、封存 |
| Memory Graph（V4） | **已部署**（使用者 2026-12-13 告知）。`memory_graph`（最多 500 筆）、`memory_link`／`memory_unlink`。App 0.4.0：記憶分頁預設的 Graph |
| 共用任務中心（V5） | **已部署**（使用者 2026-12-13 告知）。`collaboration_tasks`／`task_detail`／`task_requeue`。App 0.4.0：任務分頁的「共用任務」 |
| Agent 協作元件（0.5.0） | 只用上面已部署的 action，**沒有新增後端呼叫**。AI 之間的訊息（通訊中心）、核准／拒絕、工作區還原、任務存檔點還原都沒有 API：App 只顯示說明或唯讀 |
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

## Agent 管理（0.3.0）

設定 → Agent 管理：列出 `agents` 的每個 Agent（狀態、權限模式、到期、共用帳號），最後一列是異動紀錄。

- **能不能編輯只看伺服器的 `manageable`**，程式裡沒有寫死哪個 Agent 可以管。`manageable` 是 false 或缺少時只能檢視；`manageable` 是 true 但缺 `enabled` 或 `config_version` 時也不給編輯（送出會不知道目前狀態、或沒有版本可以防覆蓋）
- 可以改：權限模式（選項用伺服器的 `profiles`；伺服器沒回傳才用文件的 connection／read_only／workspace／collaboration）、啟用／暫停、延長期限（打開「延長期限」才送 `renew_days`，範圍 1 到 min(`max_renew_days`, 90)）
- 改了才出現底部的「放棄／儲存 N 項變更」；按儲存先跳確認視窗列出每一項變更（包含暫停時確認鍵是紅色）
- 送出的 `agent_update` 一律帶 `agent_id`、`enabled`、`profile`、`expected_config_version`（查詢時拿到的版本，數字或字串原樣送回）；沒調整期限就不送 `renew_days`
- 成功：重新讀取 `agents`（一定是寫入之後才送出的請求），畫面換成伺服器的新設定；總覽也在背景更新
- **409**：不重送、不覆蓋；重新讀取，草稿換成伺服器的最新設定，提示「設定已被其他地方更新」並列出剛才想改的，讓使用者確認後再改一次
- 寫入**不自動重試**：逾時、斷線、5xx、回應看不懂時可能已經套用，所以不重送，改成重新讀取並說明「無法確定有沒有套用」；401 會刷新 token 後重送一次（401 代表請求在驗證就被擋下）；403／400 顯示原因和伺服器訊息
- 草稿用編輯開始時的版本：背景更新拿到新版本時，沒改東西就跟著換；有改的話保留並提示「伺服器上的設定剛剛更新過」，送出會被 409 擋下
- 異動紀錄：`audit` 欄位文件沒寫死，寬鬆解碼（`changes`／`before`＋`after`／扁平欄位都認得），依日期分組、可以篩 Agent；操作者是自己的帳號顯示「你」，email 遮住大部分；像 token／金鑰的欄位和值一律遮住
- 不用管理員金鑰、不用 Agent token：寫入用的就是使用者自己的登入 token

## 記憶管理（0.4.0，V3）

記憶分頁上方切換 **Graph／Library／Timeline**，預設 Graph。

- Library：`memories` 分頁載入（每頁 30，照 `next_offset`，`next_offset` 沒往前或空頁就停，避免無限讀取）、全文搜尋（停 0.35 秒才送）、篩選來源分類（`sources`）／分享範圍／已封存，下拉重新整理。換了搜尋或篩選就清掉舊結果，讀取失敗時不會拿別的條件的結果冒充
- 權限標示：共用（藍）、個人（青）、私人（紫），每一列和詳情都有說明
- 詳情：`memory` 的標題、分享範圍、分類、標籤、Markdown 正文（App 自己的解析器：標題、清單、待辦、引用、程式碼、表格、粗體／斜體／行內碼；只開 http／https 連結）、原始 Notion 來源（有網址才有「在 Notion 開啟」）
- 新增：`memory_create`，`request_key` 在編輯畫面打開時產生、整個畫面共用：結果不確定時再按一次會送同一個 key，讓伺服器認得是同一筆
- 編輯：`memory_update` 帶 `expected_revision`＋完整正文。伺服器沒回正文或版本號時不開放編輯（不然會蓋掉原本的內容）。分享範圍只能選個人／私人；原本是共用的可以留在共用，但 App 不會把任何記憶擴大成共用（`MemoryVisibility.allowedTargets`，HubKit 有測試）
- **409**：不覆蓋。重新讀取最新版，列出別人改了哪些欄位，讓使用者選「改用最新版本」或「保留我的修改，以最新版為基準」（再按一次儲存才送）
- 寫入結果不確定（逾時、5xx、回應看不懂）：不自動重送，重新讀取；如果最新版就是剛才送出的內容就當作已儲存
- 歷史版本：`versions` 列表（時間、作者、動作都是伺服器的紀錄，沒有的不補），點進去用 `revision` 讀那一版，可以和目前版本逐行比較；還原（`memory_restore`）先確認，說明會建立新版本、分享範圍維持目前設定
- 封存／解除封存（`memory_archive`）先確認；**沒有永久刪除**
- Timeline：依列表的 `updated_at` 分天，每筆可展開 `versions`；沒有時間的放在「伺服器沒有提供時間」。不推算建立時間

## Memory Graph（0.4.0，V4）

- `memory_graph` 預設 `include_private: false`（私人記憶預設隱藏，篩選裡可以打開）；搜尋、分類、分享範圍會送給伺服器。`truncated` 是 true 時提示最多 500 筆、請縮小範圍
- 畫法：SwiftUI `Canvas`＋自己寫的力導向佈局（`HubKit/Utilities/ForceLayout.swift`，類似 d3-force：多體斥力、彈簧、置中、碰撞；同樣資料每次排出一樣的位置）。不用 WebView
- **分類中心是前端依 `scope` 產生的**：分類連線畫虛線、比較淡；伺服器的 `links` 才是記憶關聯，畫實線，有方向的（references／continues／supersedes）加箭頭，related 是雙向。同分類不會被當成有關聯（聚焦時只亮起真正有關聯的節點＋所屬分類）
- 依分類配色；節點樣式：共用＝實心＋外圈、個人＝實心、私人＝空心
- 手勢：雙指縮放（以手指位置為中心）、拖空白處平移、拖節點（放開後模擬繼續）、點節點聚焦相鄰節點並用 Sheet 開記憶詳情（可以再開編輯、歷史版本、來源）。右下角：重新置中、節點清單（VoiceOver 也可以用）、圖例
- 減少動態效果：佈局在背景直接算到穩定，不播放模擬；拖節點直接移動
- 觸覺回饋：選取節點、寫入成功／失敗
- 關聯：記憶詳情的「關聯」區塊列出這筆的所有關聯（讀含私人記憶的圖譜，寫入後才重讀），可以新增（選關係、有方向的可以對調、搜尋另一筆記憶、重複的擋下）和移除（先確認）。`memory_link`／`memory_unlink` 以伺服器回傳為準，成功後重讀

## 共用任務中心（0.4.0，V5）

任務分頁上方切換 **共用任務／最近任務**（最近任務＝原本 overview 的任務列表，保留）。

- `collaboration_tasks` 分頁載入、搜尋、狀態篩選（送給伺服器）；分類、負責 Agent、期限在已載入的任務裡篩（畫面註明）
- 上方六格：今日任務（含逾期）、即將截止（7 天內）、待認領、進行中、等待確認、已完成，點了只看那一區
- 每列：狀態、期限、分類、發現者、目前負責者、完成進度、交接狀態、繳交狀態
- 詳情：`task_detail` 的 task、checkpoint、timeline、handoffs。摘要、原始要求、截止日期、已完成工作／待完成事項、各 AI 的決定（附理由）、進度時間軸、交接歷史、相關工作區（點了開工作區詳情）、資源連結。checkpoint 欄位都可能沒有，沒有就不顯示或說明「還沒有」，不推算進度
- **成果完成 ≠ 作業已繳交**：分兩行顯示（例如成果完成但還沒繳交）
- 重新開放：只有等待中的任務（`TaskStatus.Kind.waiting`，且伺服器沒有說不行）才有按鍵；先確認，`task_requeue` 帶 `expected_revision`；409 重新讀取最新版，不覆蓋

## Agent 協作元件（0.5.0）

參考 affectUI 公開文件的八個元件功能概念，用 SwiftUI 原生元件獨立實作（沒有下載或使用它的程式碼、沒有 WebView）。資料都來自已部署的 action；伺服器沒給的欄位就不顯示，不推算。

| 元件 | 在哪裡 | 資料與限制 |
|---|---|---|
| Memory Graph | 記憶 → Graph | 縮放比例（點了重新置中）、關聯種類篩選＋分類虛線開關（只影響繪製，節點位置不跳）、節點清單搜尋；焦點卡顯示分享範圍、版本、關聯數，**伺服器有給才顯示**來源、寫入者、經由的工具、使用次數（`MemoryGraphNode.hasProvenance`） |
| Memory Panel | 記憶 → Library | 分類標籤（伺服器的分類與筆數、已封存）、沒選分類時依分類分組（「已載入 n／共 m」）、每列顯示來源與版本；往左滑封存／解除封存（先確認，沿用 `MemoryStore.archive`）、往右滑看版本（還原沿用既有的版本頁） |
| Agent Inbox | 任務 → 共用 | 列表⇄看板（右上角切換，記住選擇）。看板依狀態分欄（待認領、進行中、等待確認、已完成，有失敗／其他才多欄），iPhone 一次一欄左右滑、iPad 三欄；篩選與搜尋跟列表同一套 |
| Agent Board | 任務 → Agent | Agent 清單來自 overview：**「啟用」是後端設定，不是在線**；最後心跳有才顯示，沒有就寫「沒有心跳紀錄」。各狀態數只算已載入的共用任務（畫面寫筆數）；只出現在任務上的 Agent 標「未登記」；待接手的交接；點「看全部任務」回到共用任務並篩選該 Agent |
| Agent Handoff | 任務詳情 → 交接 | 接力（舊→新）＋每次交接；點開看傳遞的資料（依檔案、來源、事實、決定、待辦分組）、沒傳過去的項目與原因、交接當時的存檔點。**交接紀錄沒附資料就明說**，任務目前的存檔點另外標「不是交接當時的」 |
| Agent Checkpoints | 任務詳情 → 存檔點；工作區 → 版本歷史 | 任務：伺服器有給 `checkpoints`／`checkpoint_history` 才列歷史並比較前後差異（`CheckpointDiff`：新完成、新增／拿掉的待辦、新決定、摘要更新）；沒給就只顯示最新、說明看不到差異。工作區：只依 `parent_revision` 畫分支（`CheckpointLineage`），沒有 parent 就照版本號一條線；比較沿用既有的版本比較。**兩者都沒有還原 API，只能查看**（記憶版本的還原是既有功能） |
| Collaboration Stream | 任務 → 動態 | 通訊中心還沒開放 API：上方說明「AI 之間的訊息尚未開放」，不顯示任何訊息。下面是最近更新的 12 個共用任務的 `task_detail` 時間軸＋交接紀錄合成的動態（依日期分段、可篩 Agent），等你確認的任務列在最上面；部分任務讀不到時照樣顯示讀到的並註明 |
| Permission Request | 設定 → 核准要求；設定分頁的數字 | 寬鬆讀 overview 的 `permission_requests`／`approval_requests`／`pending_approvals`／`approvals`。欄位不存在＝「伺服器目前沒有提供核准要求」；有就唯讀列出（風險、範圍、狀態、到期、預覽）。**沒有核准／拒絕鍵**，App 不會改任何權限；分頁上的數字＝等待核准且沒過期的筆數 |

## 記憶庫與 AI 權限（0.7.0，2026-12-22）

**需要後端更新，正式後端還沒有部署。** 規格與 migration：`AIHub/docs/MEMORY-LIBRARIES-BACKEND.md`。後端不認得 `memory_access`（回 400）時，App 說明尚未支援，其他功能照常。

- 入口：設定 → Agent 管理 → 記憶庫與權限；單一 Agent → 記憶庫權限；記憶分頁左上角的篩選選單
- 記憶庫：新增、重新命名（「未分類」固定）；沒有刪除
- 分類：Graph、列表、時間軸都能依記憶庫篩選；新增記憶時選記憶庫；詳情、往右滑、長按可以移動單筆，篩選選單的「選取並移動」一次最多 100 筆。移動前列出哪些 AI 會新增或失去權限
- 權限：從 AI 或從記憶庫看，拒絕／唯讀／讀寫。實際權限比設定小時顯示原因（已暫停、已過期、權限模式、連線授權範圍、帳號身分）
- 儲存前列出每一項變更；送出帶矩陣版本，409 不覆蓋、重新讀取；結果不確定不重送、不當作成功
- 「尚未啟用」時設定不會生效，畫面會標明；「檢查並啟用」列出每個 AI 啟用前後可讀、可改的筆數
- 權限異動紀錄：權限、移動、新增、改名、啟用；只有 ID 與設定值，沒有記憶內容

## 0.6.0（2026-12-15）

AI Hub 上 Dot 交給 Claude Code 的五項任務：Agent 身分、官方標誌、時間格式與時間軸、任務頁分頁列、工作區 2.0。**沒有新增後端呼叫**。

### Agent Registry（`HubKit/Models/AgentIdentity.swift`）

- 全 App 共用一份：設定、任務、動態、交接、工作區、記憶、異動紀錄都經過 `AgentIdentity`＋`HubAgentLabel`／`HubAgentMark`
- 用完整 ID 解析：第一段必須正好是品牌，其餘每段都要是連線描述（oauth、read、cloud、code、cli、chat…或版本號），否則就是不認得的 Agent，顯示原 ID（伺服器有 `display_name`／`name`／`label` 就用它）、中性問號圖示。所以 `dot_cloud_oauth_read`＝Dot、`chatgpt_oauth_read`＝ChatGPT，`dotnet_helper`、`museum`、`openai` 都不是
- Claude Chat、Claude Code（`claude_code`、`cc`）、Duet 都顯示 Claude；來源 client 放在 `client`（`detailedName`＝「Claude・Claude Code」），只用在稽核
- **只在畫面上分組**：Agent 管理依品牌收成一列（`AgentGroup`），展開才看到每個連線自己的 ID、權限模式、啟用、到期；「n 個有效」＝已啟用且沒過期，舊的停用紀錄不影響。ID、權限、期限、OAuth 都沒有合併或修改，管理時還是一個一個改
- Agent 看板也依品牌分組（`AgentBoard.build` 用 `canonicalKey`）

### Agent 標誌（Assets.xcassets）

只用官方來源的原圖，不重新著色、不拉伸（PNG 只裁掉透明邊；Blossom 的 SVG 只把 viewBox 收到圖形範圍）。外框統一是同大小的圓角方塊、中性底色。

| Agent | Asset | 來源 | 授權條件（摘要） |
|---|---|---|---|
| Claude（含 Claude Code、Duet） | `ClaudeMark`（SVG） | Anthropic 新聞頁的 Media assets 壓縮包（`anthropic.com/press-kit`），Claude Spark（Clay 色） | anthropic.com/legal/trademark-guidelines：要事先核准、不能改色或比例、不能暗示背書 |
| ChatGPT | `ChatGPTMark`（SVG，淺色黑、深色白） | openai.com/brand 的 logos 壓縮包：OpenAI Blossom。ChatGPT 沒有自己的標誌，chatgpt.com 用的就是 Blossom | openai.com/brand#usage-terms：只用在跟 OpenAI 服務直接相關的地方、照原樣、不能暗示背書 |
| Codex | `CodexMark`（PNG） | 官方 macOS 安裝檔裡的 Codex App 圖示（`icon-codex.bundle`）。OpenAI 沒有提供 Codex 標誌下載 | 同 OpenAI |
| Gemini | `GeminiMark`（PNG） | gemini.google.com 網頁的 spark 圖示（gstatic.com） | Google Partner Marketing Hub：使用產品圖示要先申請核准 |
| Cue（Cue by Manus） | `CueMark`（PNG） | cue.im 的網站圖示 | cue.im/terms：未經許可不得使用 |
| Antigravity | `AntigravityMark`（0.5.0 已有） | — | — |
| Dot | 沿用原本的圖示（任務指定） | — | — |
| Muse（Meta 的個人 AI 助理，使用者 2026-12-15 確認） | `MuseMark`（PNG） | Meta 官方 Muse 介紹頁（ai.meta.com/muse）的分享圖，把中間的「M」（Jessica Hische 設計）去背裁出來，沒有改形狀、顏色。Meta 沒有提供 Muse 標誌下載 | Meta 品牌資源：使用 Meta 的商標要照品牌指南、不能暗示背書，一般用途要先取得許可 |

五家的條款都要求事先許可或不得未經許可使用；這是自用 App、只拿來標示是哪個服務，但**沒有取得正式許可**，要不要保留由使用者決定（要移除就刪 asset，`AgentIdentity.markAsset` 回傳 nil 會退回原本的圖示）。

### 時間（`HubKit/Utilities/AdaptiveTime.swift`、`DesignSystem/HubTimestamp.swift`）

- 0–59 秒「剛剛」、1–59 分鐘「N 分鐘前」（跨午夜也一樣）、同一天「上午／下午 h:mm」、同年「M 月 d 日 上午 h:mm」、跨年加「yyyy 年」；裝置時區、12 小時制，正午「下午 12:00」、午夜「上午 12:00」
- `HubTimestampText`：讀 `HubClock.shared.now`，每個整分更新、回到前景立刻更新；沒有時間顯示「沒有時間紀錄」，不拿現在時間代替
- 期限（「3 天後到期」）不是事件時間，用 `HubTime.countdown`；限時授權的完整到期時間照舊用台北時間

### 時間軸與動態

- `TaskTimelineEntry` 讀 `recorded_at`（含小數秒、`+00`、`+08:00`）、`event_type`、`revision`、`checkpoint.summary`、`waiting_reason` 等；之前沒讀 `recorded_at` 才會全部顯示「沒有時間紀錄」
- 事件種類 `TaskEventKind`：建立、認領、進度、決定、存檔、交接、等待、完成、重新開放、狀態、備註；認不得才看狀態
- 每筆用自己那一版的摘要；跟上一版一樣就寫「摘要沒有變化」，不當成新成果（`TaskTimeline.changedSummaries`）
- 等待原因只有伺服器有結構化欄位才分類，否則「等待中」
- 交接：`handoffs` 是空的但時間軸有交接事件時，交接卡列出事件並標「來源：時間軸」、接手者沒寫就寫「未記錄」
- 任務詳情時間軸：事件圖示、Agent、事件、自適應時間、「第 N 版」，前 6 筆，「展開完整紀錄」看全部；都有版本號時依版本排序
- 動態頁精簡列：標誌＋名稱（→ 接手者）、時間、「事件・第 N 版」、摘要、關聯任務；同列不再重複狀態標籤。同任務＋同 Agent（完整 ID）連續的一般事件收成一組可展開；不同 Agent、重大事件（建立、交接、等待、完成、重新開放）一定各自一列
- 任務詳情底部「重新開放給 AI 認領」改用 `safeAreaBar`：捲到底時內容停在按鈕上方，不會蓋住交接與工作區卡片

### 任務頁分頁列

- 根因：分段控制放在導覽列 `principal`；共用頁有兩個 trailing 按鈕＋`.searchable`，系統把 principal 擠到左邊，其他頁沒有就置中；而且 `switch mode` 每次重建子頁面，導覽列跟著重建、捲動位置也丟了
- 修法：分頁列移出導覽列，改成 `TaskModeBar`（`safeAreaBar(edge: .top)`，固定靠 leading、每段 64pt、高 36pt、玻璃），選取底色 `matchedGeometryEffect`＋`.snappy(duration: 0.24)`，減少動態效果時直接換；四頁去過就留在 `ZStack`（隱藏的不接收點擊、VoiceOver 看不到），捲動位置與狀態都保留；各頁的按鈕放在導覽列 trailing，只有顯示中的那頁放（`isActive`）；共用頁搜尋改成頁內搜尋欄
- UI 測試用 `taskMode-<shared|agents|stream|recent>` 點分頁

### 工作區 2.0（App 部分）

- 詳情（看最新版時）：「跨 AI 續作」卡：上一位 AI、最新版本、保存時間、摘要、未完成事項、「複製續作指令」（`WorkspaceContinuation.prompt`：find_workspace → resume_workspace → get_continuity_policy → save_checkpoint 帶 expected_revision 與新的 request_key；不含 token；依保存模式寫明要不要同意）
- 詳情：「相關任務」：最近 100 筆共用任務裡 `workspace_id` 指到這個工作區的（不用標題猜）；任務詳情的工作區卡顯示最新版本、保存模式、待辦數、最後編輯與時間
- 列表：作者品牌標誌、版本、保存模式、自適應時間、待辦；可依保存模式、最後編輯的 AI 篩選
- 建立、重新命名、封存／取消封存、切換保存模式、還原成新版本、任務關聯寫入**都沒有 API**：畫面只寫明「要等 API」，規格在 `docs/WORKSPACE-2.0-BACKEND.md`，交給有後端權限的 AI

## 結構

```
AIHub/
  project.yml                XcodeGen（不提交 .xcodeproj）
  Config/App.xcconfig        後端設定的空值；CI 的 Secrets.xcconfig 覆蓋
  scripts/write_secrets.py   CI 寫 Secrets.xcconfig（拒絕 secret／service_role key、拒絕 V1）
  Packages/HubKit/           純 Swift（Linux 可跑 swift test）
    Models/                  OverviewResponse、WorkspaceSummary、HubTask、HubAgent、TestGrant、
                             ContinuityPreferences、WorkspaceDetail／Snapshot、AgentIdentity、
                             AgentManagement（agents 回應、權限模式、異動紀錄、遮蔽）、AgentUpdate（寫入參數、草稿）
    Networking/              HubConfiguration、HubAPIClient、HubAPIError、HTTPTransport、JSONValue
    Auth/                    AuthSession、GoTrueAuthClient、SessionManager（actor，合併刷新）
                             Memory／MemoryRequests（記憶、版本、寫入參數）、MemoryGraph／MemoryGraphScene（圖譜、關聯、要畫的場景）、
                             CollaborationTask（共用任務、checkpoint、時間軸、交接與傳遞資料、分區）、JSONReader（寬鬆解碼）、
                             MemoryPanel（依分類分組）、AgentBoard（看板欄位、Agent 看板）、CheckpointLineage（版本分支線）、
                             CheckpointDiff（存檔點差異）、CollaborationStream（動態）、PermissionRequest（核准要求）
    Networking/HubAPIClient+Memories.swift   MemoryAPI、TaskCenterAPI
    Utilities/               HubDate（ISO 8601 含／不含小數秒）、RevisionDiff（逐段／逐句比較）、Markdown（解析、分天）、ForceLayout（力導向佈局）
  AIHub/
    App/                     AIHubApp、AppEnvironment（依賴注入）、AppRootView（TabView）、AppRouter
    Core/                    SessionStore、KeychainSessionStorage、HubStore、Loadable、
                             ConnectivityMonitor、PrivacyShield、MemoryStore／TaskCenterStore、HubWriteOutcome（寫入結果、WriteGate）
    DesignSystem/            HubTheme（間距、圓角、狀態色、Agent 圖示、台北時間）、HubComponents、HubSkeleton（讀取骨架）、
                             HubNotice（寫入結果提示）、MarkdownView
    Features/                Login、Overview、Workspaces（列表、詳情、版本比較）、Settings、
                             Memories（Library、Timeline、詳情、編輯、版本、關聯）、MemoryGraph（Canvas、佈局模型）、
                             Tasks（共用任務列表／看板、Agent 看板、協作動態、任務詳情、交接、存檔點、原本的最近任務）、
                             Agents（設定裡的 Agent 管理、單一 Agent 管理畫面、異動紀錄）
    Debug/FixtureEnvironment.swift、FixtureMemories.swift   只在 DEBUG：UI 測試的虛構資料（記憶、關聯、共用任務照伺服器規則回應）
  AIHubTests/                App 層狀態測試（HubStore、Agent 儲存／409／不確定、WorkspaceDetailModel、SessionStore、Keychain、
                             MemoryStore／任務中心的寫入結果、列表分頁、圖譜聚焦與縮放）
  AIHubUITests/              五個分頁、詳情、比較、深色、大字、登入、後端設定、讀取骨架、錯誤後重試、登入逾期、403、
                             Agent 管理（儲存、409、不能管理、異動紀錄）、記憶（Graph、Timeline、編輯、還原、409、新增、封存）、
                             共用任務（詳情、重新開放）、看板、Agent 看板、協作動態、交接與存檔點、工作區分支、核准要求、
                             記憶面板滑動封存、圖譜關聯篩選；截圖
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
- 401 只刷新一次再重送；403 不重試、也不改用 Agent token；400 不自動重送；寫入（agent_update）完全不自動重試
- 沒有管理員金鑰：寫入用使用者自己的 access token，權限由伺服器判斷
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
- `agents` 的真實回應：`profiles`、`audit` 的欄位文件沒寫死，App 照常見形狀寬鬆解碼；認不得的欄位原樣列在紀錄下方。格式不符時會顯示「資料格式不符」＋欄位路徑
- `renew_days` 是從今天起算還是從原本的到期時間往後延：App 不猜，只顯示「延長 N 天」，送出後顯示伺服器重新讀取的到期時間
- `agent_update` 成功的回應內容：App 不使用（只確認不是錯誤物件），一律重新讀取
- V3–V5 的真實回應：這個環境沒有使用者的帳號，`memories`／`memory`／`memory_graph`／`collaboration_tasks`／`task_detail` 只照使用者給的欄位寫寬鬆解碼（常見的別名、`{"data": …}` 包裝、數字或字串的版本號都認得），沒有跟伺服器實際回應比對過。格式不符會顯示「資料格式不符」＋欄位路徑
- `memory_link` 對同一組記憶已有關聯、`memory_unlink` 找不到關聯時伺服器回什麼：App 都當成錯誤顯示伺服器訊息，成功與否以重新讀取為準
- `task_requeue` 對不是等待中的任務回 409 還是 400：App 不會對非等待中的任務送出
- 105 筆記憶時圖譜的效能（模擬器只用 12 筆虛構資料；佈局在背景先算，畫面上限 500 筆）
- 0.5.0 讀的選用欄位伺服器目前有沒有給：記憶圖譜節點的來源／寫入者／工具／使用次數、交接紀錄的傳遞資料（items／payload／lost_items／checkpoint）、`task_detail` 的存檔歷史、overview 的核准要求。沒有給時畫面照實說明，不會壞；欄位名稱是常見寫法的猜測，伺服器開始提供後要比對一次
- Agent 看板與協作動態只算已載入的任務（看板可讀更多；動態最多讀 12 個任務的詳情）
- 實機（只有 CI 模擬器測試）；VoiceOver、Reduce Transparency 只靠程式檢查和截圖
- 0.6.0：通訊中心任務 e896ec54 的七筆真實 revision（`recorded_at`、`event_type`、`checkpoint.summary` 的實際欄位名稱）：解碼照使用者描述的欄位寫、測試用同形狀的資料，沒有拿真實回應比對過；真實 Agent ID 的完整清單（claude_code、duet 的實際 ID 寫法）也沒看過

## 測試

- `cd Packages/HubKit && swift test`（Linux／macOS 都可以；沙盒有 /opt/swift）
- CI `aihub.yml`：core-tests（Linux）、build（Release IPA → `aihub-latest`）、tests（模擬器單元測試＋UI 測試，截圖在 artifact `aihub-screenshots`）
- UI 測試的啟動參數（只在 DEBUG 有效）：`-AIHubUITestFixtures`、`-AIHubFixtureDark`、`-AIHubFixtureSignedOut`、`-AIHubFixtureScenario slow|flaky|expired|forbidden|empty|unconfigured|conflict`（conflict：第一次儲存 Agent 或記憶時模擬別的地方剛好改了，回 409）
