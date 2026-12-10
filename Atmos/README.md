# Atmos — 台灣個人天氣 App

依使用者的《Atmos — 台灣個人天氣 App 開發規劃書 v1.0》（2026-12-10）開發。
階段 0（可行性）完成，見 `docs/PHASE0.md`；階段 1 的 iOS App 從 0.1.0 起。

- Bundle ID `com.void.atmos`（使用者指定）、顯示名稱 Atmos、iOS 26 起、Swift 5 語言模式
- 裝在 **LiveContainer** 裡用：即時動態用 `LCLiveActivityAttributes`、小工具用 `LCWidgetSnapshot`（`Atmos/Services/LiveContainer/`，從 LiveContainer 原封不動複製，CI 檢查）
- 沒有後端、沒有推播（路線 B）：打開 App 時判斷，前景時每 5 分鐘更新
- CWA 授權碼、環境部 API Key：使用者在 App「設定 › 資料來源」輸入，存鑰匙圈，**不進 repo／IPA**
- 下載：`https://github.com/Eason3436/toolbox/releases/download/atmos-latest/Atmos.ipa`

| 路徑 | 內容 |
|---|---|
| `docs/PHASE0.md` | 階段 0 報告：資料實測、雷達外延回推驗證、即時動態／推播的限制、待決定事項 |
| `docs/datasets.json` | 資料集 manifest（ID、網址、授權、更新頻率、座標、單位、缺值規則、fixture） |
| `Atmos/` | iOS App：`App/`（進入點、AppModel）、`Services/`（下載快取 Feed、雷達 RainService、WeatherService、即時動態、小工具、定位、鑰匙圈）、`Features/`（今日、地點、設定） |
| `project.yml` | XcodeGen |
| `Packages/AtmosCore` | 純 Swift（不 import UIKit／SwiftUI／CoreLocation）：格點 Range 讀取、TWD67 換算、測站／鄉鎮預報／警特報／AQI 解析、雷達外延、降雨狀態機 |
| `tools/hindcast.py` | 用 CWA 歷史雷達圖做外延回推驗證（只用標準函式庫） |
| `tools/make_fixtures.py` | 從 CWA 公開資料抓樣本、裁成測試用的小檔 |

## 測試

```sh
cd Atmos/Packages/AtmosCore
swift test                                   # 57 個測試，Linux 也能跑
ATMOS_SAMPLE_DIR=/path/to/samples swift test # 另外用完整下載的格點檔驗證 Range 讀取
```

CI：`.github/workflows/atmos.yml`（改到 `Atmos/**` 就跑）：ubuntu 跑 AtmosCore 測試；xcode-27 編 IPA、發佈 `atmos-latest`。

## 資料出處

氣象資料：中央氣象署開放資料；空氣品質：環境部環境資料開放平臺。
皆依政府資料開放授權條款－第 1 版使用，App 內要標示出處。
測試用的 Fixtures 是 2026-12-10 晚間下載後裁切的真實資料。
