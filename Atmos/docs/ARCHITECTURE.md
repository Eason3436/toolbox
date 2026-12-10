# Atmos 2.0 架構

```
CWA 公開 S3／fileapi ─┐
環境部 aqx_p_432 ─────┼─► Feed（條件式下載、離線快取）─► AtmosCore 解析 ─► Resolver ─► WeatherReport ─► SwiftUI
Open-Meteo ───────────┘                                         ▲
CWA 雷達格點（HTTP Range）─► NowcastEngine（RainService）────────┘
CWA 雷達歷史 XML（Range 抽樣）─► RadarProvider ─► RadarController ─► RadarScreen（MapKit）
```

## 分層

| 層 | 位置 | 規則 |
|---|---|---|
| 核心 | `Packages/AtmosCore` | 純 Swift 6，不 import UIKit／SwiftUI／CoreLocation／MapKit；Linux 可 `swift test`。所有解析、換算、狀態機、Resolver、Wake 物理、雷達色階都在這裡，改邏輯先加測試 |
| 資料 | `Atmos/WeatherEngine/` | `WeatherRepository`（actor）平行抓所有來源、呼叫 Resolver、組 `WeatherReport`；`NowcastEngine.swift`（`RainService`）一小時降雨 |
| 雷達 | `Atmos/Radar/` | `RadarProvider`（actor，下載＋記憶體／磁碟快取）、`RadarController`（`@Observable`，影格、播放）、`RadarMapView`（MKMapView＋自訂 overlay）、`RadarScreen`、`RadarSummaryCard` |
| 畫面 | `Atmos/Features/` | `Home/`（首頁、各卡片）、`Detail/`（詳細頁）、`Places/`、`Settings/` |
| 設計 | `Atmos/DesignSystem/`、`Atmos/Scene/` | Token、卡片、Motion、Haptics、Wake 時間軸；天空場景 |
| 服務 | `Atmos/Services/` | Feed、Keys（鑰匙圈）、Locator、Places、RainActivity（LC 即時動態）、WidgetPublisher（LC 小工具）、Notifier（本機通知） |

## 統一資料模型

`WeatherReport` 是畫面唯一讀的東西。每個數值是 `Sourced<Value>`：值＋`Provenance`
（提供者、型態：觀測／預報／估計／計算／歷史觀測、產品、測站與距離、時間、解析度）。
缺資料就是 `nil`：畫面不顯示或寫「沒有資料」，不補 0。

`HourPoint.popSpan`：CWA 的降雨機率是 3 小時一段，存成同一段的每個小時都帶 `popSpan`，畫面依此畫成一段，不假裝逐時。

## Resolver（`AtmosCore/Resolver.swift`）

| 偏好 | 逐時 | 一週 | 現在 |
|---|---|---|---|
| 智慧選擇（預設） | Open-Meteo best_match，缺時用 CWA | CWA 一週（Open-Meteo 補雨量、風、日出日落） | 測站觀測 → CWA 鄉鎮預報 → Open-Meteo（標「模型」） |
| 中央氣象署 | CWA 3 天（3 小時降雨機率）＋Open-Meteo 補風、紫外線等 | CWA | 同上 |
| Open-Meteo | best_match | Open-Meteo | 同上 |
| ECMWF | ecmwf_ifs025 | Open-Meteo（ECMWF） | 同上 |

Open-Meteo 的逐時雨量、降雨機率是「前一小時」的值，Resolver 往前挪一格對齊成「這一小時」（有測試）。

## 更新時機（路線 B：沒有後端）

前景：打開 App、回到前景、每 5 分鐘、下拉。只更新目前頁、左右相鄰兩頁、目前位置。
背景：不跑。即時動態、小工具時間軸、本機通知都在更新時預先排好。

## 示範模式

啟動參數 `-AtmosDemo sunny|cloudy|night|approaching|raining|warning` 不連網、產生假報告（`App/Demo.swift`，
降雨仍經過真正的 `RainEngine`），畫面標「示範資料」。只給 Preview 和 CI 截圖用。
`-AtmosScreen radar|places|warning|detail-<metric>|scrolled-mid|scrolled-bottom` 直接打開某個畫面。
