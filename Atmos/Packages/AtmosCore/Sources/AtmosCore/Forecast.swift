import Foundation

/// 鄉鎮預報（F-D0047-001…-091，各縣市一個檔）。
/// - 奇數的「未來 3 天」：氣溫、體感、濕度是時間點（前段逐 1 小時、後段逐 3 小時，
///   2026-12-10 實測），降雨機率、天氣現象是 3 小時時段。
/// - 偶數＋2 的「未來 1 週」：全部是 12 小時時段，另有最高／最低溫、紫外線。
/// 時間點與時段原樣保留：資料不足時就顯示原始時段，不補出不存在的逐時預報。
public struct TownshipForecast: Sendable, Equatable {
    public var county: String
    public var town: String
    public var geocode: String
    public var coordinate: Coordinate?
    public var issuedAt: Date?
    public var updatedAt: Date?
    /// 依開始時間排序。時間點（DataTime）的 end 是 nil。
    public var entries: [ForecastEntry]

    public var points: [ForecastEntry] { entries.filter { $0.end == nil } }
    public var periods: [ForecastEntry] { entries.filter { $0.end != nil } }

    /// 涵蓋某一刻的時段（沒有就 nil）。
    public func period(at date: Date) -> ForecastEntry? {
        periods.first { $0.start <= date && date < ($0.end ?? $0.start) }
    }
}

public struct ForecastEntry: Sendable, Equatable {
    public var start: Date
    public var end: Date?
    /// ElementValue 的原始鍵值（英文鍵，例如 `Temperature`、`ProbabilityOfPrecipitation`）。
    public var values: [String: String]

    func number(_ key: String) -> Double? { values[key].flatMap(Num.value) }

    public var temperature: Double? { number("Temperature") }
    public var apparentTemperature: Double? { number("ApparentTemperature") }
    public var maxTemperature: Double? { number("MaxTemperature") }
    public var minTemperature: Double? { number("MinTemperature") }
    public var maxApparentTemperature: Double? { number("MaxApparentTemperature") }
    public var minApparentTemperature: Double? { number("MinApparentTemperature") }
    public var humidity: Double? { number("RelativeHumidity") }
    /// 降雨機率 %（3 小時或 12 小時，看時段長度）。CWA 用 "-" 表示沒有值。
    public var precipitationProbability: Double? { number("ProbabilityOfPrecipitation") }
    public var weather: String? { values["Weather"].flatMap { $0.isEmpty ? nil : $0 } }
    public var weatherCode: Int? { values["WeatherCode"].flatMap { Int($0) } }
    public var summary: String? { values["WeatherDescription"] }
    /// 風速 m/s；一週預報會出現 ">= 11" 這種字串，取下限。
    public var windSpeed: Double? { values["WindSpeed"].flatMap(Self.lowerBound) }
    public var beaufort: Double? { values["BeaufortScale"].flatMap(Self.lowerBound) }
    public var windDirection: String? { values["WindDirection"] }
    public var uvIndex: Double? { number("UVIndex") }
    public var uvLevel: String? { values["UVExposureLevel"] }

    static func lowerBound(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ">=", with: "").trimmingCharacters(in: .whitespaces))
    }
}

public enum ForecastParser {
    public static func townships(_ data: Data) throws -> [TownshipForecast] {
        let root = try JSONTree.object(data)
        guard let ds = JSONTree.path(root, "cwaopendata", "Dataset") as? [String: Any] else {
            throw CWAParseError.unexpectedShape("cwaopendata.Dataset")
        }
        let info = ds["DatasetInfo"] as? [String: Any] ?? [:]
        let issued = (info["IssueTime"] as? String).flatMap(Taipei.parse)
        let updated = (info["Update"] as? String).flatMap(Taipei.parse)
        var out: [TownshipForecast] = []
        for group in JSONTree.list(ds["Locations"]) {
            let county = group["LocationsName"] as? String ?? ""
            for loc in JSONTree.list(group["Location"]) {
                var merged: [String: ForecastEntry] = [:]
                for element in JSONTree.list(loc["WeatherElement"]) {
                    for t in JSONTree.list(element["Time"]) {
                        let startText = (t["DataTime"] as? String) ?? (t["StartTime"] as? String) ?? ""
                        guard let start = Taipei.parse(startText) else { continue }
                        let end = (t["EndTime"] as? String).flatMap(Taipei.parse)
                        let key = startText + "|" + ((t["EndTime"] as? String) ?? "")
                        var entry = merged[key] ?? ForecastEntry(start: start, end: end, values: [:])
                        for (k, v) in (t["ElementValue"] as? [String: Any] ?? [:]) {
                            if let s = v as? String { entry.values[k] = s }
                        }
                        // 有的資料集 ElementValue 是陣列
                        for ev in (t["ElementValue"] as? [[String: Any]] ?? []) {
                            for (k, v) in ev { if let s = v as? String { entry.values[k] = s } }
                        }
                        merged[key] = entry
                    }
                }
                let lat = Num.value(loc["Latitude"]), lon = Num.value(loc["Longitude"])
                out.append(TownshipForecast(
                    county: county,
                    town: loc["LocationName"] as? String ?? "",
                    geocode: loc["Geocode"] as? String ?? "",
                    coordinate: lat.flatMap { la in lon.map { Coordinate(latitude: la, longitude: $0) } },
                    issuedAt: issued, updatedAt: updated,
                    entries: merged.values.sorted { ($0.start, $0.end ?? $0.start) < ($1.start, $1.end ?? $1.start) }))
            }
        }
        return out
    }
}

/// 縣市 → 鄉鎮預報資料集。F-D0047-001（宜蘭縣 3 天）、-003（宜蘭縣 1 週）…，
/// 每個縣市兩個連號；-089／-091 是全台縣市層級（不是鄉鎮）。
public enum TownshipDataset {
    /// 依 CWA 資料集順序（宜蘭縣＝001 起，每縣市 +4）。
    public static let counties: [String] = [
        "宜蘭縣", "桃園市", "新竹縣", "苗栗縣", "彰化縣", "南投縣", "雲林縣", "嘉義縣", "屏東縣", "臺東縣",
        "花蓮縣", "澎湖縣", "基隆市", "新竹市", "嘉義市", "臺北市", "高雄市", "新北市", "臺中市", "臺南市",
        "連江縣", "金門縣",
    ]

    /// 回傳（3 天, 1 週）的資料集 ID；不認得的縣市回傳 nil。
    public static func ids(forCounty county: String) -> (threeDay: String, week: String)? {
        let name = county.replacingOccurrences(of: "台", with: "臺")
        guard let i = counties.firstIndex(of: name) else { return nil }
        let n = 1 + i * 4
        return (String(format: "F-D0047-%03d", n), String(format: "F-D0047-%03d", n + 2))
    }
}
