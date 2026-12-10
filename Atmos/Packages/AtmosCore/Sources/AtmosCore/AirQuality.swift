import Foundation

/// 環境部 AQX_P_432 即時空氣品質指標（每小時）。
/// 回傳是 JSON 陣列、值都是字串；時間 `2026/12/10 20:00:00` 是台灣時間。
/// 缺值（"" 、"-"、"ND"、"x"）一律 nil，不以 0 代替。
public struct AirQualitySnapshot: Sendable, Equatable, Identifiable {
    public init(id: String, stationName: String, county: String, coordinate: Coordinate?, observedAt: Date?,
                aqi: Int?, status: String?, mainPollutant: String?, pollutants: [Pollutant]) {
        self.id = id
        self.stationName = stationName
        self.county = county
        self.coordinate = coordinate
        self.observedAt = observedAt
        self.aqi = aqi
        self.status = status
        self.mainPollutant = mainPollutant
        self.pollutants = pollutants
    }

    public var id: String                // siteid
    public var stationName: String
    public var county: String
    public var coordinate: Coordinate?
    public var observedAt: Date?
    public var aqi: Int?
    /// 環境部給的狀態文字（良好、普通…）。
    public var status: String?
    /// 指標污染物（AQI ≤ 50 時通常是空的）。
    public var mainPollutant: String?
    public var pollutants: [Pollutant]

    public var category: AQICategory? { aqi.map(AQICategory.init(aqi:)) }

    public func value(_ kind: PollutantKind) -> Double? {
        pollutants.first { $0.kind == kind }?.value
    }
}

public struct Pollutant: Sendable, Equatable {
    public init(kind: PollutantKind, value: Double) {
        self.kind = kind
        self.value = value
    }

    public var kind: PollutantKind
    public var value: Double
}

public enum PollutantKind: String, Sendable, CaseIterable, Codable {
    case pm25 = "pm2.5", pm10, o3, o3_8hr, co, co_8hr, so2, no2, nox, no
    case pm25Avg = "pm2.5_avg", pm10Avg = "pm10_avg", so2Avg = "so2_avg"

    public var unit: String {
        switch self {
        case .pm25, .pm10, .pm25Avg, .pm10Avg: "μg/m³"
        case .co, .co_8hr: "ppm"
        case .o3, .o3_8hr, .so2, .so2Avg, .no2, .nox, .no: "ppb"
        }
    }

    public var label: String {
        switch self {
        case .pm25: "PM2.5"
        case .pm10: "PM10"
        case .o3: "O₃"
        case .o3_8hr: "O₃（8 小時）"
        case .co: "CO"
        case .co_8hr: "CO（8 小時）"
        case .so2: "SO₂"
        case .no2: "NO₂"
        case .nox: "NOx"
        case .no: "NO"
        case .pm25Avg: "PM2.5（移動平均）"
        case .pm10Avg: "PM10（移動平均）"
        case .so2Avg: "SO₂（移動平均）"
        }
    }
}

/// 環境部 AQI 等級（官方分級）。
public enum AQICategory: Int, Sendable, Codable, CaseIterable, Comparable {
    case good, moderate, sensitive, unhealthy, veryUnhealthy, hazardous

    public init(aqi: Int) {
        switch aqi {
        case ...50: self = .good
        case ...100: self = .moderate
        case ...150: self = .sensitive
        case ...200: self = .unhealthy
        case ...300: self = .veryUnhealthy
        default: self = .hazardous
        }
    }

    public var label: String {
        switch self {
        case .good: "良好"
        case .moderate: "普通"
        case .sensitive: "對敏感族群不健康"
        case .unhealthy: "對所有族群不健康"
        case .veryUnhealthy: "非常不健康"
        case .hazardous: "危害"
        }
    }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public enum AirQualityParser {
    public static func snapshots(_ data: Data) throws -> [AirQualitySnapshot] {
        let json = try JSONSerialization.jsonObject(with: data)
        // 舊版 API 包在 {"records": [...]}，v2 直接是陣列
        let rows = (json as? [[String: Any]]) ?? ((json as? [String: Any])?["records"] as? [[String: Any]])
        guard let rows else { throw CWAParseError.unexpectedShape("aqx_p_432") }
        return rows.compactMap { r in
            guard let id = text(r["siteid"]), let name = text(r["sitename"]) else { return nil }
            let lat = number(r["latitude"]), lon = number(r["longitude"])
            return AirQualitySnapshot(
                id: id, stationName: name, county: text(r["county"]) ?? "",
                coordinate: lat.flatMap { la in lon.map { Coordinate(latitude: la, longitude: $0) } },
                observedAt: text(r["publishtime"]).flatMap(Taipei.parse),
                aqi: number(r["aqi"]).map { Int($0) },
                status: text(r["status"]),
                mainPollutant: text(r["pollutant"]),
                pollutants: PollutantKind.allCases.compactMap { k in number(r[k.rawValue]).map { Pollutant(kind: k, value: $0) } })
        }
    }

    static func text(_ any: Any?) -> String? {
        guard let s = (any as? String)?.trimmingCharacters(in: .whitespaces), !s.isEmpty, s != "-" else { return nil }
        return s
    }

    static func number(_ any: Any?) -> Double? {
        guard let s = text(any), let v = Double(s), v >= 0 else { return nil }  // "ND"、"x"、負值 → nil
        return v
    }

    /// 最近、而且有 AQI 的測站（距離要讓 UI 顯示）。
    public static func nearest(_ list: [AirQualitySnapshot], to here: Coordinate, maxDistance: Double = 25_000)
        -> (snapshot: AirQualitySnapshot, distance: Double)? {
        list.compactMap { s -> (AirQualitySnapshot, Double)? in
            guard s.aqi != nil, let c = s.coordinate else { return nil }
            return (s, c.distance(to: here))
        }
        .filter { $0.1 <= maxDistance }
        .min { $0.1 < $1.1 }
        .map { (snapshot: $0.0, distance: $0.1) }
    }
}
