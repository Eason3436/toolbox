import Foundation

/// 經緯度（十進位度）。App 內一律是 WGS84（GPS），TWD67 只在對應 CWA 格點時才用。
public struct Coordinate: Sendable, Hashable, Codable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// 大圓距離（公尺）。
    public func distance(to other: Coordinate) -> Double {
        let r = 6_371_000.0
        let p1 = latitude * .pi / 180, p2 = other.latitude * .pi / 180
        let dp = p2 - p1
        let dl = (other.longitude - longitude) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * atan2(sqrt(a), sqrt(1 - a))
    }
}

/// CWA 的雷達、降雨格點是 TWD67 經緯網格；GPS 是 WGS84。
/// 兩者在台灣差約 800 公尺（大於半格 0.0125°），所以要先換算才能對到正確格點。
///
/// 位移量是用 CWA 自動氣象站（O-A0001-001，876 站，2026-12-10）同時提供的兩組座標
/// 取平均：WGS84 − TWD67 ＝ 緯度 −0.00182°、經度 +0.00813°。
/// 本島誤差在 ±0.0005° 內（遠小於格距）；離島精度較差，但對格點對應影響有限。
public enum Datum {
    public static let twd67ToWGS84Latitude = -0.00182
    public static let twd67ToWGS84Longitude = 0.00813

    public static func twd67(fromWGS84 c: Coordinate) -> Coordinate {
        Coordinate(latitude: c.latitude - twd67ToWGS84Latitude, longitude: c.longitude - twd67ToWGS84Longitude)
    }

    public static func wgs84(fromTWD67 c: Coordinate) -> Coordinate {
        Coordinate(latitude: c.latitude + twd67ToWGS84Latitude, longitude: c.longitude + twd67ToWGS84Longitude)
    }
}

/// 台灣時間。
public enum Taipei {
    public static let timeZone = TimeZone(identifier: "Asia/Taipei")!

    /// CWA 的時間是 `2026-12-10T20:30:00+08:00`；也接受 `2026-12-10 20:30:00`（環境部格式，視為台灣時間）。
    public static func parse(_ text: String) -> Date? {
        let s = text.trimmingCharacters(in: .whitespaces)
        if s.isEmpty || s == "-99" { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy/MM/dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyyMMddHHmm"] {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
}
