# Atmos（暫定名）— 台灣個人天氣 App

依使用者的《Atmos — 台灣個人天氣 App 開發規劃書 v1.0》（2026-12-10）開發。
目前在**階段 0（可行性）**：還沒有 iOS App target，只有資料調查、驗證工具和純 Swift 核心。

| 路徑 | 內容 |
|---|---|
| `docs/PHASE0.md` | 階段 0 報告：資料實測、雷達外延回推驗證、即時動態／推播的限制、待決定事項 |
| `docs/datasets.json` | 資料集 manifest（ID、網址、授權、更新頻率、座標、單位、缺值規則、fixture） |
| `Packages/AtmosCore` | 純 Swift（不 import UIKit／SwiftUI／CoreLocation）：格點 Range 讀取、TWD67 換算、測站／鄉鎮預報／警特報／AQI 解析、雷達外延、降雨狀態機 |
| `tools/hindcast.py` | 用 CWA 歷史雷達圖做外延回推驗證（只用標準函式庫） |
| `tools/make_fixtures.py` | 從 CWA 公開資料抓樣本、裁成測試用的小檔 |

## 測試

```sh
cd Atmos/Packages/AtmosCore
swift test                                   # 40 個測試，Linux 也能跑
ATMOS_SAMPLE_DIR=/path/to/samples swift test # 另外用完整下載的格點檔驗證 Range 讀取
```

CI：`.github/workflows/atmos.yml`（ubuntu-latest，改到 `Atmos/**` 就跑）。

## 資料出處

氣象資料：中央氣象署開放資料；空氣品質：環境部環境資料開放平臺。
皆依政府資料開放授權條款－第 1 版使用，App 內要標示出處。
測試用的 Fixtures 是 2026-12-10 晚間下載後裁切的真實資料。
