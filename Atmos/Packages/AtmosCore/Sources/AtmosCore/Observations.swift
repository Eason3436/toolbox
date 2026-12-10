import Foundation

/// 測站觀測（O-A0001-001 自動氣象站、O-A0003-001 局屬氣象站）。
/// CWA 以 "-99"、"-990.0" 之類的負值表示缺測；這裡一律變成 nil，不當成 0。
public struct StationObservation: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var coordinate: Coordinate          // WGS84
    public var altitude: Double?               // 公尺
    public var county: String
    public var town: String
    public var townCode: String
    public var observedAt: Date
    public var weather: String?                // 「陰有雨」；自動站常缺
    public var temperature: Double?            // °C
    public var humidity: Double?               // %
    public var windSpeed: Double?              // m/s
    public var windDirection: Double?          // 度
    public var gust: Double?                   // m/s
    public var pressure: Double?               // hPa
    public var precipitationToday: Double?     // 今日累積 mm（"Now"）
    public var uvIndex: Double?
    public var dailyHigh: Double?
    public var dailyLow: Double?
    /// 能見度（公里；局屬站才有，">30" 這種取下限）。
    public var visibility: Double? = nil
}

/// 雨量站（O-A0002-001）：10 分鐘、1／3／6／12／24 小時累積雨量。
public struct RainGaugeObservation: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var coordinate: Coordinate
    public var altitude: Double?
    public var county: String
    public var town: String
    public var observedAt: Date
    public var past10Min: Double?
    public var past1Hour: Double?
    public var past3Hours: Double?
    public var past24Hours: Double?
    public var today: Double?
}

public enum CWAParseError: Error, Equatable {
    case unexpectedShape(String)
}

/// 「-99」「-990.0」「X」「T」等缺值字串 → nil；"T"（微量）→ 0.0。
enum Num {
    static func value(_ any: Any?) -> Double? {
        guard let s = (any as? String) ?? (any as? NSNumber).map({ $0.stringValue }) else { return nil }
        let t = s.trimmingCharacters(in: .whitespaces)
        if t == "T" { return 0 }  // 雨量微量
        guard let v = Double(t) else { return nil }
        if v <= -98 { return nil }  // -99、-990、-999 等
        return v
    }
}

enum JSONTree {
    static func object(_ data: Data) throws -> [String: Any] {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CWAParseError.unexpectedShape("root")
        }
        return o
    }

    static func path(_ root: Any?, _ keys: String...) -> Any? {
        var cur = root
        for k in keys {
            cur = (cur as? [String: Any])?[k]
        }
        return cur
    }

    /// CWA 的單筆資料有時是物件、有時是陣列。
    static func list(_ any: Any?) -> [[String: Any]] {
        if let a = any as? [[String: Any]] { return a }
        if let o = any as? [String: Any] { return [o] }
        return []
    }

    static func string(_ any: Any?) -> String? {
        guard let s = any as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || t == "-99" ? nil : t
    }
}

public enum StationParser {
    public static func observations(_ data: Data) throws -> [StationObservation] {
        let root = try JSONTree.object(data)
        guard let stations = JSONTree.path(root, "cwaopendata", "dataset", "Station") else {
            throw CWAParseError.unexpectedShape("cwaopendata.dataset.Station")
        }
        return JSONTree.list(stations).compactMap { s in
            guard let id = s["StationId"] as? String, let name = s["StationName"] as? String,
                  let obs = JSONTree.path(s, "ObsTime", "DateTime") as? String, let at = Taipei.parse(obs),
                  let geo = s["GeoInfo"] as? [String: Any], let coord = wgs84(geo) else { return nil }
            let w = s["WeatherElement"] as? [String: Any] ?? [:]
            return StationObservation(
                id: id, name: name, coordinate: coord,
                altitude: Num.value(geo["StationAltitude"]),
                county: geo["CountyName"] as? String ?? "",
                town: geo["TownName"] as? String ?? "",
                townCode: geo["TownCode"] as? String ?? "",
                observedAt: at,
                weather: JSONTree.string(w["Weather"]),
                temperature: Num.value(w["AirTemperature"]),
                humidity: Num.value(w["RelativeHumidity"]),
                windSpeed: Num.value(w["WindSpeed"]),
                windDirection: Num.value(w["WindDirection"]),
                gust: Num.value(JSONTree.path(w, "GustInfo", "PeakGustSpeed")),
                pressure: Num.value(w["AirPressure"]),
                precipitationToday: Num.value(JSONTree.path(w, "Now", "Precipitation")),
                uvIndex: Num.value(w["UVIndex"]),
                dailyHigh: Num.value(JSONTree.path(w, "DailyExtreme", "DailyHigh", "TemperatureInfo", "AirTemperature")),
                dailyLow: Num.value(JSONTree.path(w, "DailyExtreme", "DailyLow", "TemperatureInfo", "AirTemperature")),
                visibility: (w["VisibilityDescription"] as? String).flatMap { Num.value($0.replacingOccurrences(of: ">", with: "").replacingOccurrences(of: "<", with: "")) })
        }
    }

    public static func rainGauges(_ data: Data) throws -> [RainGaugeObservation] {
        let root = try JSONTree.object(data)
        guard let stations = JSONTree.path(root, "cwaopendata", "dataset", "Station") else {
            throw CWAParseError.unexpectedShape("cwaopendata.dataset.Station")
        }
        return JSONTree.list(stations).compactMap { s in
            guard let id = s["StationId"] as? String, let name = s["StationName"] as? String,
                  let obs = JSONTree.path(s, "ObsTime", "DateTime") as? String, let at = Taipei.parse(obs),
                  let geo = s["GeoInfo"] as? [String: Any], let coord = wgs84(geo) else { return nil }
            let r = s["RainfallElement"] as? [String: Any] ?? [:]
            func p(_ k: String) -> Double? { Num.value(JSONTree.path(r, k, "Precipitation")) }
            return RainGaugeObservation(
                id: id, name: name, coordinate: coord, altitude: Num.value(geo["StationAltitude"]),
                county: geo["CountyName"] as? String ?? "", town: geo["TownName"] as? String ?? "",
                observedAt: at, past10Min: p("Past10Min"), past1Hour: p("Past1hr"), past3Hours: p("Past3hr"),
                past24Hours: p("Past24hr"), today: p("Now"))
        }
    }

    private static func wgs84(_ geo: [String: Any]) -> Coordinate? {
        let coords = JSONTree.list(geo["Coordinates"])
        guard let c = coords.first(where: { ($0["CoordinateName"] as? String) == "WGS84" }) ?? coords.first,
              let lat = Num.value(c["StationLatitude"]), let lon = Num.value(c["StationLongitude"]) else { return nil }
        if (c["CoordinateName"] as? String) == "TWD67" {
            return Datum.wgs84(fromTWD67: Coordinate(latitude: lat, longitude: lon))
        }
        return Coordinate(latitude: lat, longitude: lon)
    }
}

/// 挑附近「有效」的測站：距離、高度差、資料新鮮度都要能在 UI 上看到。
public struct StationMatch<S: Sendable>: Sendable {
    public var station: S
    public var distance: Double        // 公尺
    public var altitudeDifference: Double?
    public var age: TimeInterval
}

public enum StationPicker {
    /// - Parameters:
    ///   - has: 這個測站有沒有需要的值（例如氣溫不是 nil）
    ///   - maxDistance: 超過就不用（預設 10 公里）
    ///   - maxAge: 觀測太舊就不用（預設 90 分鐘）
    public static func nearest(
        _ stations: [StationObservation], to here: Coordinate, altitude: Double? = nil, now: Date,
        maxDistance: Double = 10_000, maxAge: TimeInterval = 90 * 60,
        has: (StationObservation) -> Bool = { $0.temperature != nil }
    ) -> StationMatch<StationObservation>? {
        stations
            .filter { has($0) && now.timeIntervalSince($0.observedAt) <= maxAge }
            .map { s in
                StationMatch(station: s, distance: s.coordinate.distance(to: here),
                             altitudeDifference: zip(s.altitude, altitude).map { $0 - $1 },
                             age: now.timeIntervalSince(s.observedAt))
            }
            .filter { $0.distance <= maxDistance }
            .min { $0.distance < $1.distance }
    }

    public static func nearestGauge(
        _ gauges: [RainGaugeObservation], to here: Coordinate, now: Date,
        maxDistance: Double = 5_000, maxAge: TimeInterval = 30 * 60
    ) -> StationMatch<RainGaugeObservation>? {
        gauges
            .filter { $0.past10Min != nil && now.timeIntervalSince($0.observedAt) <= maxAge }
            .map { StationMatch(station: $0, distance: $0.coordinate.distance(to: here), altitudeDifference: nil,
                                age: now.timeIntervalSince($0.observedAt)) }
            .filter { $0.distance <= maxDistance }
            .min { $0.distance < $1.distance }
    }
}

private func zip(_ a: Double?, _ b: Double?) -> (Double, Double)? {
    guard let a, let b else { return nil }
    return (a, b)
}
