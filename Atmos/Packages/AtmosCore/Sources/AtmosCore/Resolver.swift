import Foundation

// MARK: - 資料出處

public enum Provider: String, Sendable, Codable {
    case cwa, openMeteo, moenv, app

    public var name: String {
        switch self {
        case .cwa: "中央氣象署"
        case .openMeteo: "Open-Meteo"
        case .moenv: "環境部"
        case .app: "Atmos 計算"
        }
    }
}

/// 資料型態：觀測、預報、估計、推算要分清楚，畫面上看得出來。
public enum DataKind: String, Sendable, Codable {
    case observation         // 測站實測
    case forecast            // 官方或模型預報
    case estimated           // App 自己的估計（例如雷達外延）
    case derived             // 用其他數值算出來的（例如露點）
    case historicalObservation

    public var label: String {
        switch self {
        case .observation: "觀測"
        case .forecast: "預報"
        case .estimated: "估計"
        case .derived: "計算"
        case .historicalObservation: "歷史觀測"
        }
    }
}

/// 一個數值從哪來。所有時間都是絕對時間（Date），顯示時才換成當地時區。
public struct Provenance: Sendable, Equatable, Codable {
    public var provider: Provider
    public var kind: DataKind
    /// 模型或資料集，例如「ECMWF IFS 0.25°」「F-D0047-061」。
    public var product: String?
    public var stationName: String?
    public var stationDistance: Double?
    /// 觀測時間或預報發布時間。
    public var time: Date?
    /// 時間解析度（例如「1 小時」「3 小時」「10 分鐘」）。
    public var resolution: String?

    public init(provider: Provider, kind: DataKind, product: String? = nil, stationName: String? = nil,
                stationDistance: Double? = nil, time: Date? = nil, resolution: String? = nil) {
        self.provider = provider
        self.kind = kind
        self.product = product
        self.stationName = stationName
        self.stationDistance = stationDistance
        self.time = time
        self.resolution = resolution
    }

    /// 「中央氣象署 · 觀測 · 彰化」
    public var shortLabel: String {
        [provider.name, kind.label, stationName ?? product].compactMap { $0 }.joined(separator: " · ")
    }
}

public struct Sourced<Value: Sendable & Equatable>: Sendable, Equatable {
    public var value: Value
    public var source: Provenance
    public init(_ value: Value, _ source: Provenance) { self.value = value; self.source = source }
}

// MARK: - 統一的逐時、逐日資料

/// 一小時。每個欄位都可能沒有（nil），不補 0。
public struct HourPoint: Sendable, Equatable, Identifiable {
    public var time: Date
    public var temperature: Double?
    public var apparentTemperature: Double?
    public var humidity: Double?
    public var dewPoint: Double?
    /// 降雨機率 %；`popSpan` 不是 nil 時，這是那個時段（例如 CWA 的 3 小時）的機率，不是這一小時的。
    public var precipitationProbability: Double?
    public var popSpan: DateInterval?
    /// 這一小時的雨量 mm（Open-Meteo：前一小時累積，已對齊成「這一小時」）。
    public var precipitation: Double?
    public var windSpeed: Double?        // km/h
    public var windDirection: Double?
    public var windGust: Double?         // km/h
    public var pressureMSL: Double?
    public var visibility: Double?       // 公尺
    public var uvIndex: Double?
    public var cloudCover: Double?
    public var condition: Condition?
    public var isDay: Bool?

    public var id: Date { time }

    public init(time: Date) { self.time = time }
}

public struct HourlySeries: Sendable, Equatable {
    public init(points: [HourPoint], source: Provenance, popResolutionHours: Int, supplement: Provenance?) {
        self.points = points
        self.source = source
        self.popResolutionHours = popResolutionHours
        self.supplement = supplement
    }

    public var points: [HourPoint]
    /// 氣溫、天氣這些主要欄位的來源。
    public var source: Provenance
    /// 降雨機率的解析度（小時）。CWA 是 3 小時時段。
    public var popResolutionHours: Int
    /// 主來源沒有、從別的來源補進來的欄位（例如 CWA 優先時，風和紫外線來自 Open-Meteo）。
    public var supplement: Provenance?

    public func points(on day: Date, calendar: Calendar) -> [HourPoint] {
        points.filter { calendar.isDate($0.time, inSameDayAs: day) }
    }
}

public struct DayForecast: Sendable, Equatable, Identifiable {
    public init(date: Date, high: Double?, low: Double?, precipitationProbability: Double?, precipitationSum: Double?,
                condition: Condition?, uvIndexMax: Double?, windSpeedMax: Double?, windGustMax: Double?,
                sunrise: Date?, sunset: Date?, source: Provenance) {
        self.date = date
        self.high = high
        self.low = low
        self.precipitationProbability = precipitationProbability
        self.precipitationSum = precipitationSum
        self.condition = condition
        self.uvIndexMax = uvIndexMax
        self.windSpeedMax = windSpeedMax
        self.windGustMax = windGustMax
        self.sunrise = sunrise
        self.sunset = sunset
        self.source = source
    }

    public var date: Date
    public var high: Double?
    public var low: Double?
    public var precipitationProbability: Double?
    public var precipitationSum: Double?
    public var condition: Condition?
    public var uvIndexMax: Double?
    public var windSpeedMax: Double?
    public var windGustMax: Double?
    public var sunrise: Date?
    public var sunset: Date?
    public var source: Provenance

    public var id: Date { date }
}

/// 使用者的來源偏好（設定 › 資料來源）。
public enum SourcePreference: String, Sendable, Codable, CaseIterable {
    case smart, cwa, openMeteo, ecmwf

    public var label: String {
        switch self {
        case .smart: "智慧選擇"
        case .cwa: "中央氣象署優先"
        case .openMeteo: "Open-Meteo 最佳組合"
        case .ecmwf: "ECMWF 優先"
        }
    }

    public var model: OpenMeteo.Model { self == .ecmwf ? .ecmwf : .bestMatch }
}

// MARK: - 選來源

/// 依偏好與資料可用性挑來源。規則（見 docs/WEATHER_PROVIDERS.md）：
/// - 不平均不同來源；每一項只用一個來源，畫面標出來源。
/// - 逐時：智慧選擇用 Open-Meteo（真的逐時）；CWA 優先時用 CWA 的時間點，降雨機率保持 3 小時時段。
/// - 一週：智慧選擇與 CWA 優先用 CWA 一週預報（官方）；沒有時才用 Open-Meteo。
public enum Resolver {
    public static func hourly(om: OpenMeteo.Forecast?, cwa: TownshipForecast?, preference: SourcePreference,
                              calendar: Calendar) -> HourlySeries? {
        let omSeries = om.flatMap { openMeteoSeries($0) }
        switch preference {
        case .smart, .openMeteo, .ecmwf:
            if let omSeries { return omSeries }
            return cwa.flatMap { cwaSeries($0, supplement: nil) }
        case .cwa:
            if let cwa, var s = cwaSeries(cwa, supplement: om) {
                if om != nil { s.supplement = omSeries?.source }
                return s
            }
            return omSeries
        }
    }

    static func openMeteoSeries(_ f: OpenMeteo.Forecast) -> HourlySeries? {
        guard !f.hours.isEmpty else { return nil }
        var points: [HourPoint] = []
        for (i, h) in f.hours.enumerated() {
            var p = HourPoint(time: h.time)
            p.temperature = h.temperature
            p.apparentTemperature = h.apparentTemperature
            p.humidity = h.humidity
            p.dewPoint = h.dewPoint
            // Open-Meteo 的 precipitation、precipitation_probability 在時間 t 是「前一小時」（t−1h…t）；
            // 這裡改成「從 t 開始的這一小時」，跟畫面的時間軸一致
            let next = i + 1 < f.hours.count ? f.hours[i + 1] : nil
            p.precipitationProbability = next?.precipitationProbability
            p.precipitation = next?.precipitation
            p.windSpeed = h.windSpeed
            p.windDirection = h.windDirection
            p.windGust = h.windGust
            p.pressureMSL = h.pressureMSL
            p.visibility = h.visibility
            p.uvIndex = h.uvIndex
            p.cloudCover = h.cloudCover
            p.condition = Condition(wmo: h.weatherCode)
            p.isDay = h.isDay
            points.append(p)
        }
        return HourlySeries(points: points,
                            source: Provenance(provider: .openMeteo, kind: .forecast, product: f.model.label, resolution: "1 小時"),
                            popResolutionHours: 1, supplement: nil)
    }

    /// CWA 鄉鎮 3 天預報：時間點（氣溫、體感、濕度）原樣；天氣、降雨機率掛在所屬的 3 小時時段上。
    static func cwaSeries(_ f: TownshipForecast, supplement om: OpenMeteo.Forecast?) -> HourlySeries? {
        let pts = f.points.filter { $0.temperature != nil }
        guard !pts.isEmpty else { return nil }
        let points: [HourPoint] = pts.map { e in
            var p = HourPoint(time: e.start)
            p.temperature = e.temperature
            p.apparentTemperature = e.apparentTemperature
            p.humidity = e.humidity
            if let period = f.period(at: e.start) {
                p.precipitationProbability = period.precipitationProbability
                p.popSpan = DateInterval(start: period.start, end: period.end ?? period.start)
                p.condition = Condition(cwaText: period.weather) ?? Condition(cwaCode: period.weatherCode)
            }
            // CWA 沒有的欄位：同一小時的 Open-Meteo
            if let h = om?.hour(at: e.start) {
                p.windSpeed = h.windSpeed
                p.windDirection = h.windDirection
                p.windGust = h.windGust
                p.uvIndex = h.uvIndex
                p.cloudCover = h.cloudCover
                p.pressureMSL = h.pressureMSL
                p.visibility = h.visibility
                p.dewPoint = h.dewPoint
                p.isDay = h.isDay
            }
            if p.dewPoint == nil, let t = p.temperature, let rh = p.humidity { p.dewPoint = Thermo.dewPoint(temperature: t, humidity: rh) }
            return p
        }
        return HourlySeries(points: points,
                            source: Provenance(provider: .cwa, kind: .forecast, product: "鄉鎮天氣預報", time: f.issuedAt,
                                               resolution: "1–3 小時"),
                            popResolutionHours: 3, supplement: nil)
    }

    public static func daily(om: OpenMeteo.Forecast?, cwaWeek: TownshipForecast?, preference: SourcePreference,
                             calendar: Calendar, now: Date) -> [DayForecast] {
        let today = calendar.startOfDay(for: now)
        let omDays: [DayForecast] = (om?.days ?? []).filter { $0.date >= today }.map { d in
            DayForecast(date: d.date, high: d.high, low: d.low, precipitationProbability: d.precipitationProbability,
                        precipitationSum: d.precipitationSum, condition: Condition(wmo: d.weatherCode),
                        uvIndexMax: d.uvIndexMax, windSpeedMax: d.windSpeedMax, windGustMax: d.windGustMax,
                        sunrise: d.sunrise, sunset: d.sunset,
                        source: Provenance(provider: .openMeteo, kind: .forecast, product: om?.model.label, resolution: "1 天"))
        }
        let useCWA = preference == .smart || preference == .cwa
        guard useCWA, let cwaWeek else { return omDays }
        let days = ForecastDigest.days(cwaWeek).filter { $0.date >= today }
        guard !days.isEmpty else { return omDays }
        return days.map { d in
            let main = d.main
            let omDay = omDays.first { calendar.isDate($0.date, inSameDayAs: d.date) }
            return DayForecast(date: d.date, high: d.high, low: d.low, precipitationProbability: d.precipitationProbability,
                               precipitationSum: omDay?.precipitationSum,
                               condition: Condition(cwaText: main?.weather) ?? Condition(cwaCode: main?.weatherCode),
                               uvIndexMax: d.uvIndex ?? omDay?.uvIndexMax, windSpeedMax: omDay?.windSpeedMax,
                               windGustMax: omDay?.windGustMax, sunrise: omDay?.sunrise, sunset: omDay?.sunset,
                               source: Provenance(provider: .cwa, kind: .forecast, product: "鄉鎮一週預報",
                                                  time: cwaWeek.issuedAt, resolution: "12 小時"))
        }
    }
}
