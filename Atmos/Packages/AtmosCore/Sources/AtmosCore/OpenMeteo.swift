import Foundation

/// Open-Meteo 預報 API（https://open-meteo.com，資料 CC BY 4.0；非商業免費、每天 1 萬次，不用金鑰）。
/// 只用來補 CWA 沒有的：真正的逐時序列（降雨機率、雨量、風、陣風、露點、氣壓、能見度、雲量、紫外線）
/// 和 10 天預報。它是全球模型的格點預報，不是測站觀測，畫面一律標「模型」。
public enum OpenMeteo {
    /// 使用者在設定裡選的模型。`bestMatch` 由 Open-Meteo 依地點挑高解析度模型組合。
    public enum Model: String, Sendable, Codable, CaseIterable {
        case bestMatch = "best_match"
        case ecmwf = "ecmwf_ifs025"
        case gfs = "gfs_seamless"
        case icon = "icon_seamless"
        case jma = "jma_seamless"

        public var label: String {
            switch self {
            case .bestMatch: "Open-Meteo 最佳組合"
            case .ecmwf: "ECMWF IFS 0.25°"
            case .gfs: "NOAA GFS"
            case .icon: "DWD ICON"
            case .jma: "日本氣象廳 JMA"
            }
        }
    }

    static let hourlyFields = [
        "temperature_2m", "apparent_temperature", "relative_humidity_2m", "dew_point_2m",
        "precipitation_probability", "precipitation", "weather_code", "cloud_cover",
        "wind_speed_10m", "wind_direction_10m", "wind_gusts_10m", "pressure_msl", "surface_pressure",
        "visibility", "uv_index", "is_day",
    ]
    static let dailyFields = [
        "weather_code", "temperature_2m_max", "temperature_2m_min", "apparent_temperature_max",
        "apparent_temperature_min", "precipitation_probability_max", "precipitation_sum", "uv_index_max",
        "sunrise", "sunset", "wind_speed_10m_max", "wind_gusts_10m_max", "wind_direction_10m_dominant",
    ]
    static let currentFields = [
        "temperature_2m", "apparent_temperature", "relative_humidity_2m", "weather_code", "cloud_cover",
        "wind_speed_10m", "wind_direction_10m", "wind_gusts_10m", "pressure_msl", "precipitation", "is_day",
    ]

    /// 預報網址：昨天＋接下來 10 天、逐時、台灣時間、時間用 Unix 秒（不用處理時區字串）、風速 km/h。
    public static func url(at c: Coordinate, model: Model = .bestMatch) -> URL {
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        comps.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", c.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", c.longitude)),
            URLQueryItem(name: "current", value: currentFields.joined(separator: ",")),
            URLQueryItem(name: "hourly", value: hourlyFields.joined(separator: ",")),
            URLQueryItem(name: "daily", value: dailyFields.joined(separator: ",")),
            URLQueryItem(name: "timezone", value: "Asia/Taipei"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "wind_speed_unit", value: "kmh"),
            URLQueryItem(name: "past_days", value: "1"),
            URLQueryItem(name: "forecast_days", value: "10"),
            URLQueryItem(name: "models", value: model.rawValue),
        ]
        return comps.url!
    }

    public struct Hour: Sendable, Equatable, Codable {
        public var time: Date
        public var temperature: Double?
        public var apparentTemperature: Double?
        public var humidity: Double?
        public var dewPoint: Double?
        /// 這一小時的降雨機率 %（模型給的就是逐時，不是 3 小時）。
        public var precipitationProbability: Double?
        /// 前一小時的累積雨量 mm（Open-Meteo 的 hourly precipitation 是「前一小時總和」）。
        public var precipitation: Double?
        public var weatherCode: Int?
        public var cloudCover: Double?
        public var windSpeed: Double?          // km/h
        public var windDirection: Double?      // 度，風「從」哪裡來
        public var windGust: Double?           // km/h
        public var pressureMSL: Double?        // hPa，海平面氣壓
        public var surfacePressure: Double?    // hPa，地面氣壓
        public var visibility: Double?         // 公尺
        public var uvIndex: Double?
        public var isDay: Bool?
    }

    public struct Day: Sendable, Equatable, Codable {
        public var date: Date                  // 當天 00:00（台灣時間）
        public var weatherCode: Int?
        public var high: Double?
        public var low: Double?
        public var apparentHigh: Double?
        public var apparentLow: Double?
        public var precipitationProbability: Double?
        public var precipitationSum: Double?
        public var uvIndexMax: Double?
        public var sunrise: Date?
        public var sunset: Date?
        public var windSpeedMax: Double?
        public var windGustMax: Double?
        public var windDirection: Double?
    }

    public struct Current: Sendable, Equatable, Codable {
        public var time: Date
        public var temperature: Double?
        public var apparentTemperature: Double?
        public var humidity: Double?
        public var weatherCode: Int?
        public var cloudCover: Double?
        public var windSpeed: Double?
        public var windDirection: Double?
        public var windGust: Double?
        public var pressureMSL: Double?
        public var precipitation: Double?
        public var isDay: Bool?
    }

    public struct Forecast: Sendable, Equatable, Codable {
        public var latitude: Double
        public var longitude: Double
        public var elevation: Double?
        public var model: Model
        public var current: Current?
        public var hours: [Hour]
        public var days: [Day]

        /// 某一刻所在的那一小時（hourly 的時間是整點；取 time ≤ date 的最後一筆）。
        public func hour(at date: Date) -> Hour? {
            hours.last { $0.time <= date && date.timeIntervalSince($0.time) < 3600 }
        }
    }

    public enum ParseError: Error, Equatable {
        case apiError(String)
        case unexpectedShape
    }

    public static func parse(_ data: Data, model: Model = .bestMatch) throws -> Forecast {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ParseError.unexpectedShape }
        if (root["error"] as? Bool) == true { throw ParseError.apiError(root["reason"] as? String ?? "") }
        guard let lat = num(root["latitude"]), let lon = num(root["longitude"]) else { throw ParseError.unexpectedShape }

        var hours: [Hour] = []
        if let h = root["hourly"] as? [String: Any], let times = h["time"] as? [Any] {
            func col(_ k: String) -> [Double?] { (h[k] as? [Any] ?? []).map(num) }
            let t = times.map(num)
            let temp = col("temperature_2m"), app = col("apparent_temperature"), rh = col("relative_humidity_2m")
            let dew = col("dew_point_2m"), pop = col("precipitation_probability"), pr = col("precipitation")
            let code = col("weather_code"), cloud = col("cloud_cover"), ws = col("wind_speed_10m")
            let wd = col("wind_direction_10m"), wg = col("wind_gusts_10m"), msl = col("pressure_msl")
            let sp = col("surface_pressure"), vis = col("visibility"), uv = col("uv_index"), day = col("is_day")
            for i in t.indices {
                guard let ts = t[i] else { continue }
                func v(_ a: [Double?]) -> Double? { i < a.count ? a[i] : nil }
                hours.append(Hour(time: Date(timeIntervalSince1970: ts), temperature: v(temp), apparentTemperature: v(app),
                                  humidity: v(rh), dewPoint: v(dew), precipitationProbability: v(pop),
                                  precipitation: v(pr), weatherCode: v(code).map { Int($0) }, cloudCover: v(cloud),
                                  windSpeed: v(ws), windDirection: v(wd), windGust: v(wg), pressureMSL: v(msl),
                                  surfacePressure: v(sp), visibility: v(vis), uvIndex: v(uv), isDay: v(day).map { $0 >= 0.5 }))
            }
        }

        var days: [Day] = []
        if let d = root["daily"] as? [String: Any], let times = d["time"] as? [Any] {
            func col(_ k: String) -> [Double?] { (d[k] as? [Any] ?? []).map(num) }
            let t = times.map(num)
            let code = col("weather_code"), hi = col("temperature_2m_max"), lo = col("temperature_2m_min")
            let ahi = col("apparent_temperature_max"), alo = col("apparent_temperature_min")
            let pop = col("precipitation_probability_max"), sum = col("precipitation_sum"), uv = col("uv_index_max")
            let rise = col("sunrise"), set = col("sunset"), ws = col("wind_speed_10m_max"), wg = col("wind_gusts_10m_max")
            let wd = col("wind_direction_10m_dominant")
            for i in t.indices {
                guard let ts = t[i] else { continue }
                func v(_ a: [Double?]) -> Double? { i < a.count ? a[i] : nil }
                days.append(Day(date: Date(timeIntervalSince1970: ts), weatherCode: v(code).map { Int($0) }, high: v(hi), low: v(lo),
                                apparentHigh: v(ahi), apparentLow: v(alo), precipitationProbability: v(pop),
                                precipitationSum: v(sum), uvIndexMax: v(uv),
                                sunrise: v(rise).map { Date(timeIntervalSince1970: $0) },
                                sunset: v(set).map { Date(timeIntervalSince1970: $0) },
                                windSpeedMax: v(ws), windGustMax: v(wg), windDirection: v(wd)))
            }
        }

        var current: Current?
        if let c = root["current"] as? [String: Any], let ts = num(c["time"]) {
            current = Current(time: Date(timeIntervalSince1970: ts), temperature: num(c["temperature_2m"]),
                              apparentTemperature: num(c["apparent_temperature"]), humidity: num(c["relative_humidity_2m"]),
                              weatherCode: num(c["weather_code"]).map { Int($0) }, cloudCover: num(c["cloud_cover"]),
                              windSpeed: num(c["wind_speed_10m"]), windDirection: num(c["wind_direction_10m"]),
                              windGust: num(c["wind_gusts_10m"]), pressureMSL: num(c["pressure_msl"]),
                              precipitation: num(c["precipitation"]), isDay: num(c["is_day"]).map { $0 >= 0.5 })
        }
        return Forecast(latitude: lat, longitude: lon, elevation: num(root["elevation"]), model: model,
                        current: current, hours: hours, days: days)
    }

    /// JSON 的數字（null、NaN → nil）。
    static func num(_ any: Any?) -> Double? {
        if let n = any as? NSNumber {
            // JSONSerialization 把 true/false 也變成 NSNumber；這裡沒有布林欄位，照數字讀
            let v = n.doubleValue
            return v.isFinite ? v : nil
        }
        if let d = any as? Double { return d.isFinite ? d : nil }
        if let i = any as? Int { return Double(i) }
        return nil
    }
}
