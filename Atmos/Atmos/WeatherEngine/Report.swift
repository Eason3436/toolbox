import AtmosCore
import Foundation

/// 一個地點的完整天氣（畫面只讀這個，不碰各平台的原始回應）。
/// 每一塊都可能缺：缺就不顯示、或寫「沒有資料」，不補 0；每個數值帶出處（觀測／預報／估計／計算）。
struct WeatherReport: Sendable {
    struct Station: Sendable, Equatable {
        var name: String
        var distance: Double
        var observedAt: Date
    }

    /// 現在的天氣。
    struct Now: Sendable {
        var temperature: Sourced<Double>?
        var apparentTemperature: Sourced<Double>?
        var humidity: Sourced<Double>?
        var dewPoint: Sourced<Double>?
        var windSpeed: Sourced<Double>?          // km/h
        var windDirection: Double?
        var windGust: Sourced<Double>?           // km/h
        /// 測站氣壓（測站高度的氣壓，不是海平面）
        var stationPressure: Sourced<Double>?
        /// 海平面氣壓（模型）
        var seaLevelPressure: Sourced<Double>?
        var visibility: Sourced<Double>?         // km
        var uvIndex: Sourced<Double>?
        var rainToday: Sourced<Double>?          // mm，今天 0 點起
        var cloudCover: Double?
        var condition: Sourced<Condition>?
    }

    struct Air: Sendable {
        var snapshot: AirQualitySnapshot
        var distance: Double
    }

    /// 現在有效的警特報：縣市層級的判定（W-C0033-001）＋官方全文（W-C0033-002）。
    struct ActiveWarning: Sendable, Identifiable {
        var warning: WeatherWarning
        var bulletin: WarningBulletin?
        var id: String { warning.title + (warning.validFrom.map { "\($0.timeIntervalSince1970)" } ?? "") }
        /// 「警報」比「特報」嚴重
        var isSevere: Bool { warning.significance.contains("警報") || warning.phenomenon.contains("豪雨") || warning.phenomenon.contains("颱風") }
    }

    var place: Place
    var town: Town?
    var coordinate: Coordinate
    var generatedAt: Date
    var preference: SourcePreference = .smart

    var station: Station?
    var now = Now()
    var todayHigh: Sourced<Double>?
    var todayLow: Sourced<Double>?
    var hourly: HourlySeries?
    var days: [DayForecast] = []
    var warnings: [ActiveWarning] = []
    var air: Air?
    var airNearby: [Air] = []
    var airMissingKey = false
    var rain: RainService.Output?
    var sun: Sun.Times?
    var twilight: Sun.Times?
    var openMeteo: OpenMeteo.Forecast?
    /// 各來源的問題（連不上、資料過舊…），照實列出。
    var problems: [String] = []
    /// 有資料是離線時的舊資料。
    var isStale = false
    /// 示範資料（只有 SwiftUI Preview 與 CI 截圖會用；畫面會標「示範資料」）。
    var isDemo = false

    var isDaytime: Bool { Sun.isDaytime(generatedAt, at: coordinate) }
    var sunElevation: Double { Sun.elevation(at: generatedAt, at: coordinate) }

    var condition: Condition? { now.condition?.value }

    var symbol: String { (condition ?? .cloudy).symbol(daytime: isDaytime) }

    /// 天空場景。
    var scene: SceneState {
        var s = SceneState()
        s.condition = condition ?? .cloudy
        s.isDay = isDaytime
        s.sunElevation = sunElevation
        s.cloudCover = (now.cloudCover ?? 50) / 100
        if let f = rain?.forecast, f.resolutionMinutes == 10, let r = f.segments.first?.rate,
           [RainState.raining, .intensifying, .easing].contains(f.state) {
            s.rainRate = r
            // 雷達說正在下，但測站描述不是雨：場景照雷達下雨
            if !s.condition.isWet { s.condition = r >= 10 ? .heavyRain : (r >= 2.5 ? .rain : .lightRain) }
        }
        s.windDirection = now.windDirection
        s.windSpeed = now.windSpeed?.value ?? 0
        return s
    }

    var rainState: RainState { rain?.forecast.state ?? .unknown }

    /// 雨快來、正在下：首頁把降雨卡往前放、放大。
    var rainIsRelevant: Bool {
        [RainState.approaching, .raining, .intensifying, .easing].contains(rainState)
    }

    /// 接下來 24 小時（從這一小時開始）。
    func nextHours(_ n: Int = 25) -> [HourPoint] {
        guard let pts = hourly?.points else { return [] }
        let start = generatedAt.addingTimeInterval(-3599)
        return Array(pts.filter { $0.time >= start }.prefix(n))
    }

    /// 這一小時。
    var currentHour: HourPoint? {
        hourly?.points.last { $0.time <= generatedAt && generatedAt.timeIntervalSince($0.time) < 3 * 3600 }
    }
}

extension Sourced where Value == Double {
    var kindTag: String { source.kind.label }
}
