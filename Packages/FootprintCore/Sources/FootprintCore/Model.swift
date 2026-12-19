import Foundation

/// 交通方式（來自 Google 時間軸的活動類型，或使用者指定）。
public enum TravelMode: String, Codable, Sendable, CaseIterable {
    case walking, running, cycling, motorcycling, car, bus
    case train, highSpeedRail, subway, monorail, tram
    case ferry, flying, cableCar, stationary, unknown

    /// 用哪一種路網匹配；船、飛機、纜車、停留、未知沒有對應的路網，一律不修（保留原軌跡）。
    public var profile: RoadProfile? {
        switch self {
        case .walking, .running: return .foot
        case .cycling: return .bike
        case .motorcycling, .car, .bus: return .car
        case .train, .highSpeedRail, .subway, .monorail, .tram: return .rail
        case .ferry, .flying, .cableCar, .stationary, .unknown: return nil
        }
    }

    public var label: String {
        switch self {
        case .walking: return "步行"
        case .running: return "跑步"
        case .cycling: return "自行車"
        case .motorcycling: return "機車"
        case .car: return "汽車"
        case .bus: return "公車"
        case .train: return "火車"
        case .highSpeedRail: return "高鐵"
        case .subway: return "捷運／地鐵"
        case .monorail: return "單軌"
        case .tram: return "電車"
        case .ferry: return "渡輪"
        case .flying: return "飛機"
        case .cableCar: return "纜車"
        case .stationary: return "停留"
        case .unknown: return "未知"
        }
    }

    /// 合理的最高平均速度（m/s）。補上的路線比這個還快，就當作找錯路。
    public var maxSpeed: Double {
        switch self {
        case .walking: return 3.5
        case .running: return 6.5
        case .cycling: return 15
        case .motorcycling, .car, .bus: return 50
        case .train: return 50
        case .highSpeedRail: return 95
        case .subway: return 30
        case .monorail: return 25
        case .tram: return 22
        case .ferry: return 25
        case .flying: return 300
        case .cableCar: return 12
        case .stationary, .unknown: return 50
        }
    }

    /// 軌道交通：這種交通方式能走哪些軌道、偏好哪些（權重越小越偏好；沒列 = 不能走）。
    /// 例如捷運不會走到旁邊的高鐵軌道上，單軌只走單軌。
    public var railWeights: [RoadClass: Float]? {
        switch self {
        case .train: return [.rail: 1, .highSpeedRail: 1.2, .lightRail: 1.3, .subway: 2]
        case .highSpeedRail: return [.highSpeedRail: 1, .rail: 1.5]
        case .subway: return [.subway: 1, .lightRail: 1.2, .rail: 2]
        case .monorail: return [.monorail: 1]
        case .tram: return [.tram: 1, .lightRail: 1.2, .funicular: 1]
        default: return nil
        }
    }

    /// 解析 Google 時間軸各版本的活動名稱（"in passenger vehicle"、"IN_PASSENGER_VEHICLE"、"WALKING"…）。
    public static func parse(_ raw: String) -> TravelMode {
        let s = raw.lowercased().replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        switch s {
        case "walking", "on foot", "walk", "hiking": return .walking
        case "running", "run": return .running
        case "cycling", "on bicycle", "bicycle", "in bicycle", "biking": return .cycling
        case "motorcycling", "in motorcycle", "motorcycle", "in two wheeler", "moped", "scooter": return .motorcycling
        case "in passenger vehicle", "in vehicle", "in car", "driving", "in taxi", "taxi", "car", "in road vehicle": return .car
        case "in bus", "bus": return .bus
        case "in train", "train", "in rail vehicle", "in commuter train": return .train
        case "in high speed train", "high speed train", "high speed rail": return .highSpeedRail
        case "in subway", "subway", "metro", "in metro", "in light rail", "light rail": return .subway
        case "in monorail", "monorail": return .monorail
        case "in tram", "tram", "in funicular", "funicular": return .tram
        case "in cable car", "in gondola lift", "cable car", "gondola": return .cableCar
        case "in ferry", "ferry", "sailing", "boating", "in boat": return .ferry
        case "flying", "in plane", "plane", "in airplane": return .flying
        case "still", "stationary": return .stationary
        default: return .unknown
        }
    }
}

/// 路網類型。
public enum RoadProfile: String, Codable, Sendable, CaseIterable {
    case car, bike, foot
    /// 鐵路、高鐵、捷運、輕軌、單軌、路面電車（OSM `railway=*`）。
    case rail

    public var label: String {
        switch self {
        case .car: return "汽機車"
        case .bike: return "自行車"
        case .foot: return "步行"
        case .rail: return "軌道"
        }
    }
}

/// 路線（補上的點）是從哪裡來的。匯出的 GPX 會標記，讓之後看得出哪些是推估的。
public enum RouteSource: String, Codable, Sendable, Hashable {
    /// 本機 OSM 道路網（汽機車、自行車、步行）
    case osmRoad = "osm-road"
    /// 本機 OSM 軌道網
    case osmRail = "osm-rail"
    /// 使用者手繪（直線連接控制點，不經過路網）
    case manual = "manual"
}

/// 一個定位點。
public struct TrackPoint: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable {
        /// 原始定位點：時間絕對不改，位置可能被吸附到道路。
        case original
        /// 依路網補上的點：位置是道路，時間是依道路速度估算的。
        case inferred
    }

    public var coordinate: Coordinate
    /// 解析好的時間（排序、計算用）。
    public var time: Date
    /// 來源檔案裡的時間字串，匯出時原樣寫回（原始點）。
    public var timeText: String
    public var elevation: Double?
    public var kind: Kind
    /// 原始點被移動過時，原本的位置。
    public var originalCoordinate: Coordinate?
    /// 使用者手動拖曳過。
    public var isManual: Bool
    /// 補上的點：路線來源與交通方式（原始點是 nil）。
    public var routeSource: RouteSource?
    public var mode: TravelMode?

    public init(coordinate: Coordinate, time: Date, timeText: String? = nil, elevation: Double? = nil,
                kind: Kind = .original, originalCoordinate: Coordinate? = nil, isManual: Bool = false,
                routeSource: RouteSource? = nil, mode: TravelMode? = nil) {
        self.coordinate = coordinate
        self.time = time
        self.timeText = timeText ?? ISOTime.format(time)
        self.elevation = elevation
        self.kind = kind
        self.originalCoordinate = originalCoordinate
        self.isManual = isManual
        self.routeSource = routeSource
        self.mode = mode
    }
}

/// 一段軌跡（GPX 的 trkseg）。
public struct TrackSegment: Codable, Sendable, Hashable {
    public var points: [TrackPoint]
    public init(points: [TrackPoint]) { self.points = points }
}

/// 一條軌跡（GPX 的 trk；從時間軸匯入時一天一條）。
public struct FootprintTrack: Codable, Sendable, Hashable {
    public var name: String?
    public var segments: [TrackSegment]
    public init(name: String?, segments: [TrackSegment]) {
        self.name = name
        self.segments = segments
    }

    public var pointCount: Int { segments.reduce(0) { $0 + $1.points.count } }
}

/// 一段移動（Google 時間軸的 activity）。
public struct Activity: Codable, Sendable, Hashable {
    public var start: Date
    public var end: Date
    public var mode: TravelMode
    public var probability: Double
    public var distance: Double?

    public init(start: Date, end: Date, mode: TravelMode, probability: Double = 1, distance: Double? = nil) {
        self.start = start
        self.end = end
        self.mode = mode
        self.probability = probability
        self.distance = distance
    }
}

/// 匯入的足跡。
public struct FootprintDocument: Codable, Sendable, Hashable {
    public var tracks: [FootprintTrack]
    public var activities: [Activity]

    public init(tracks: [FootprintTrack], activities: [Activity] = []) {
        self.tracks = tracks
        self.activities = activities
    }

    public var pointCount: Int { tracks.reduce(0) { $0 + $1.pointCount } }
    public var allPoints: [TrackPoint] { tracks.flatMap { $0.segments.flatMap(\.points) } }

    public var timeRange: ClosedRange<Date>? {
        let times = allPoints.map(\.time)
        guard let lo = times.min(), let hi = times.max() else { return nil }
        return lo...hi
    }

    /// 把另一份（例如時間軸 JSON 的活動）合併進來。
    public mutating func merge(_ other: FootprintDocument) {
        tracks += other.tracks
        activities = (activities + other.activities).sorted { $0.start < $1.start }
    }
}

/// ISO 8601 時間：自己解析，接受有無小數秒、Z 或 ±hh:mm。
public enum ISOTime {
    public static func parse(_ text: String) -> Date? {
        let s = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard s.count >= 19 else { return nil }
        func num(_ from: Int, _ len: Int) -> Int? {
            guard from + len <= s.count else { return nil }
            var v = 0
            for i in from..<(from + len) {
                let c = s[i]
                guard c >= 48 && c <= 57 else { return nil }
                v = v * 10 + Int(c - 48)
            }
            return v
        }
        guard let y = num(0, 4), s[4] == 45, let mo = num(5, 2), s[7] == 45, let d = num(8, 2),
              s[10] == 84 || s[10] == 116 || s[10] == 32,
              let h = num(11, 2), s[13] == 58, let mi = num(14, 2), s[16] == 58, let se = num(17, 2)
        else { return nil }
        var i = 19
        var fraction = 0.0
        if i < s.count, s[i] == 46 || s[i] == 44 {
            i += 1
            var scale = 0.1
            while i < s.count, s[i] >= 48 && s[i] <= 57 {
                fraction += Double(s[i] - 48) * scale
                scale /= 10
                i += 1
            }
        }
        var offset = 0
        if i < s.count {
            if s[i] == 90 || s[i] == 122 { i += 1 } else if s[i] == 43 || s[i] == 45 {
                let sign = s[i] == 45 ? -1 : 1
                guard let oh = num(i + 1, 2) else { return nil }
                var om = 0
                if i + 3 < s.count {
                    if s[i + 3] == 58 { om = num(i + 4, 2) ?? 0 } else { om = num(i + 3, 2) ?? 0 }
                }
                offset = sign * (oh * 3600 + om * 60)
            } else { return nil }
        }
        guard (1...12).contains(mo), (1...31).contains(d), h < 24, mi < 60, se < 61 else { return nil }
        let days = daysFromCivil(y, mo, d)
        let seconds = Double(days * 86_400 + h * 3600 + mi * 60 + se - offset) + fraction
        return Date(timeIntervalSince1970: seconds)
    }

    /// UTC、整數秒（"2026-06-24T01:02:03Z"）。
    public static func format(_ date: Date) -> String {
        let t = Int((date.timeIntervalSince1970).rounded(.down))
        var days = t / 86_400, rem = t % 86_400
        if rem < 0 { rem += 86_400; days -= 1 }
        let (y, m, d) = civilFromDays(days)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02dZ", y, m, d, rem / 3600, rem % 3600 / 60, rem % 60)
    }

    /// 本地日期字串（軌跡名稱用）。
    public static func dayString(_ date: Date, timeZone: TimeZone) -> String {
        let t = Int(date.timeIntervalSince1970.rounded(.down)) + timeZone.secondsFromGMT(for: date)
        var days = t / 86_400
        if t % 86_400 < 0 { days -= 1 }
        let (y, m, d) = civilFromDays(days)
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    // Howard Hinnant 的公曆演算法。
    static func daysFromCivil(_ y0: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func civilFromDays(_ z0: Int) -> (Int, Int, Int) {
        let z = z0 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }
}

public struct FootprintError: Error, LocalizedError, Sendable, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
