# Atmos 2.0 測試報告

日期：2026-12-10。分支 `claude/optimistic-hypatia-ary67f`。
沙盒沒有 Xcode：iOS 部分以 GitHub Actions（xcode-27 runner）為編譯器，模擬器截圖由 CI 產生（artifact `atmos-screenshots`）。

用語：
- **已實作**：程式寫好了。
- **已編譯**：Xcode 27 編過 IPA。
- **已測試**：有自動測試或模擬器截圖實際跑過。
- **已通過**：測試結果符合預期。
- **尚未驗證**：寫好、編過，但沒在實機或真實情境確認。
- **受限**：平台或帳號條件做不到。
- **尚未完成**：沒做。

## 自動測試（AtmosCore，Linux `swift test`，CI ubuntu 也跑）

80 個測試、2 個跳過（需要另外下載的完整格點樣本）、0 失敗。2.0 新增的：

| 項目 | 測試 | 結果 |
|---|---|---|
| Open-Meteo 解析（null、unixtime、錯誤回應） | `OpenMeteoTests` | 已通過（fixture 依官方文件手寫，**未對照真實回應**） |
| 前一小時雨量對齊到這一小時 | `OpenMeteoTests` | 已通過 |
| Resolver：偏好、CWA 3 小時降雨機率 `popSpan`、缺值回退 | `OpenMeteoTests` | 已通過 |
| 天氣現象對應（CWA 文字／代碼、WMO） | `ConditionTests` | 已通過 |
| Wake 物理（慢拖幾乎不動、快拖彈起後 2 秒內停、尾波由舊到新消退、能量不超過 1、dt 上限） | `WakePhysicsTests` | 已通過 |
| 雷達色階（CWA 對照點、0 以下透明、地圖 10 dBZ 門檻）、稀疏讀取、麥卡托重取樣、外延 | `RadarTests` | 已通過 |
| 警特報全文解析（真實 W-C0033-002 fixture）、縣市與「北海岸」等區域判斷 | `BulletinTests` | 已通過 |
| 曙暮光、太陽仰角 | `SunV2Tests` | 已通過 |
| 雨勢變大狀態 | `IntensifyingTests` | 已通過 |

## 編譯

| 項目 | 結果 |
|---|---|
| Release IPA（iphoneos，未簽名） | 已編譯 |
| Debug（iphonesimulator） | 已編譯 |
| LiveContainer 共用檔一致性（cmp） | 已通過 |

## 模擬器截圖（CI）

示範情境 sunny／cloudy／night／approaching／raining／warning，加上捲動位置、詳細頁（天氣狀況、降雨、風、空氣品質、日出日落）、警特報全文、地點清單；
真實資料：定位彰化市（公開 S3 不用金鑰，有 Open-Meteo，沒有環境部 Key），首頁與雷達地圖。

第一輪（commit `55d71bf`）發現、已修：
1. 模擬器時區是 UTC，逐時、日出日落、雷達時間差 8 小時 → 先試 App 啟動時設 `NSTimeZone.default`（第二輪確認**無效**，`Date.formatted()` 不跟），改成每個時間格式都明確用 Asia/Taipei（`Date.FormatStyle.taipei`），圖表另外設環境時區。
2. 雷達地圖整片青色（0–10 dBZ 晴空回波）→ 地圖只畫 10 dBZ 以上。
3. 降雨詳細頁截圖是空白（報告還沒出來就開了詳細頁）→ 詳細頁改讀即時報告；截圖等報告出來才開。
4. 真實資料第二次開啟時顯示「還沒有資料」（scenePhase 沒觸發更新）→ 第一次出現時也觸發，2 秒內只做一次；沒有報告時顯示載入中。
5. 底部按鈕壓在卡片文字上 → 底部加淡出。
6. 下午以後「最高／最低」只剩今晚的值（例：20°/20°）→ 加入 Open-Meteo 今天全天的高低溫。
7. 示範資料沒有雷達切片時，雷達摘要的位置點壓在提示文字上 → 沒有回波圖時不畫點。

第二輪（commit `1855253`）：雷達地圖只剩降雨回波、地圖看得清楚；降雨詳細頁有內容；今日高低溫合理（真實資料 26°／18°）；底部淡出正常；
真實資料第二次開啟顯示載入中（Debug 模擬器解析整份 CWA 檔案要十幾秒，Release 實機速度**尚未驗證**）。時區仍錯 → 見上面第 1 項的第二次修正。

第三輪（commit `ccec1df`）：時間全部正確（日出 6:30、日落 17:11、雷達「凌晨 1:10 最新」、逐時從現在的下一小時開始）；
真實資料（定位彰化市、2026-12-11 凌晨）：陸上強風特報官方全文、測站觀測、Open-Meteo 逐時、CWA 一週、雷達摘要卡（地圖＋附近回波＋「雨區往南南西移動，每 10 分鐘約 8 公里」）、
雷達地圖（10 dBZ 以上回波、最新＋歷史影格）都有資料；沒有環境部 Key 時空氣品質卡寫「需要環境部 API Key」。
前兩張截圖是白畫面（安裝後冷啟動超過 6 秒），之後的都正常 → CI 先開一次暖機。這是 CI 等待時間的問題，不是畫面錯誤，但**冷啟動時間在實機上尚未量測**。

## 尚未驗證（需要實機）

- Wake 拖曳手感、觸覺回饋頻率、120 Hz 下的流暢度（模擬器截圖看不到互動）
- 天空動畫的耗電、低電量模式切換、減少動態效果
- VoiceOver 實際朗讀、Dynamic Type 最大字級的版面
- 雷達地圖在 LiveContainer 裡的效能（歷史 12 張 × 約 0.5 MB 下載）
- 本機下雨通知（LiveContainer 要對 Atmos 打開「修復本地通知」）
- 即時動態「雨勢會變大」的文字
- 環境部 API Key 輸入後的 AQI（CI 沒有 Key）
- Open-Meteo 真實回應（沙盒被限流；CI 的真實資料截圖有拿到，但沒有逐欄比對）

## 受限

- **APNs、推播開啟即時動態、後端排程通知**：SideStore 免費 Apple ID 沒有推播權限；使用者選路線 B（不架後端）。即時動態、通知只在打開 App 更新時排定。
- **WeatherKit**：需要付費開發者帳號。
- **Atmos 自己的小工具／即時動態 extension**：裝在 LiveContainer 裡，用 LiveContainer 的通用小工具與即時動態。

## 尚未完成

- 環境部空品預報（aqf_p_01）：欄位沒驗證，不做
- NCDR 災防告警
- 多模型驗證引擎（P1）
- 雷達：衛星雲圖、風場粒子、閃電、單站回波、離線預先下載
- Instruments 效能量測（沒有實機與 Instruments）
