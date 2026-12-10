# Atmos Changelog

App 內的更新日誌在 `Atmos/Features/Settings/ChangelogView.swift`；這裡是開發者版。

## 2.0.0 — 2026-12-10

依《Atmos 2.0 — Master Development Specification》重構。

- AtmosCore：`OpenMeteo`（解析、模型選擇）、`Resolver`（統一資料模型、出處 `Provenance`、使用者偏好）、`Condition`、
  `UVCategory`、露點、`RadarColorScale`（從 CWA 雷達圖反推）、`SparseGrid`／`RadarRaster`／`RadarTimeline`、
  `WakePhysics`、`WarningBulletin`（W-C0033-002 全文）、`Sun.civilTwilight`／`elevation`、`RainState.intensifying`
- App：Design System 2.0、天空場景引擎、新首頁（動態順序、左右滑、底部列）、逐時／一週／數值卡、
  詳細頁（Swift Charts＋Wake）、雷達地圖（歷史 2 小時＋外延 1 小時、圖層、透明度／速度）、地點清單＋設定、
  本機下雨通知、示範模式
- 移除：舊的今日頁（`Features/Today`）、`WeatherService`（改成 `WeatherEngine/Repository.swift`）
- CI：模擬器截圖 job
- 文件：`docs/` 下 ARCHITECTURE、DESIGN_SYSTEM、WEATHER_PROVIDERS、RADAR_ENGINE、NOWCAST_ENGINE、MOTION_SYSTEM、TEST_REPORT；`ThirdPartyNotices.md`

## 0.1.0 — 2026-12-10

第一版：今日頁、雷達外延一小時降雨、LiveContainer 即時動態與小工具、地點、離線快取。
