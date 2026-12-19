import Foundation

/// 某一種交通方式能走的有向路網，附空間索引。
public struct RoadNetwork: Sendable {
    public struct Edge: Sendable {
        public var from: Int32
        public var to: Int32
        /// 公尺
        public var length: Float
        /// 依道路類型／速限預估的通過秒數（含終點紅綠燈的平均等待）。不是歷史實際車速。
        public var seconds: Float
        public var wayID: Int64
        /// 同一段路反方向的那條邊（沒有 = -1）。
        public var twin: Int32
        public var roadClass: RoadClass
        /// 跟 OSM 路的節點順序相反。
        public var reversed: Bool
    }

    public let profile: RoadProfile
    public private(set) var coordinates: [Coordinate] = []
    public private(set) var edges: [Edge] = []
    var outStart: [Int32] = []
    var outEdges: [Int32] = []
    private var grid: [Int64: [Int32]] = [:]
    private var lonScale = 1.0
    static let cellSize = 120.0

    public var nodeCount: Int { coordinates.count }
    public var isEmpty: Bool { edges.isEmpty }

    /// 平均紅綠燈等待（秒）：只在汽機車路網加。
    public static let signalDelay: Float = 5

    public init(extract: OSMExtract, profile: RoadProfile, signalDelay: Float = RoadNetwork.signalDelay) {
        self.profile = profile
        var index: [Int64: Int32] = [:]
        var signalNode: [Bool] = []
        func node(_ id: Int64) -> Int32? {
            if let i = index[id] { return i }
            guard let c = extract.nodes[id] else { return nil }
            let i = Int32(coordinates.count)
            index[id] = i
            coordinates.append(c)
            signalNode.append(extract.signals.contains(id))
            return i
        }
        var pending: [(Int32, Int32, Float, Float, Int64, RoadClass, Bool, Bool)] = []
        for way in extract.ways {
            guard let rule = RoadRule(tags: way.tags, profile: profile) else { continue }
            var previous: Int32?
            for ref in way.nodes {
                guard let current = node(ref) else { previous = nil; continue }
                if let p = previous, p != current {
                    let length = Float(Geo.distance(coordinates[Int(p)], coordinates[Int(current)]))
                    if length > 0.01 {
                        pending.append((p, current, length, Float(rule.speed), way.id, rule.roadClass, rule.forward, rule.backward))
                    }
                }
                previous = current
            }
        }
        for (a, b, length, speed, wayID, roadClass, forward, backward) in pending {
            let base = length / speed
            var fwd: Int32 = -1
            if forward {
                fwd = Int32(edges.count)
                let delay = profile == .car && signalNode[Int(b)] ? signalDelay : 0
                edges.append(Edge(from: a, to: b, length: length, seconds: base + delay, wayID: wayID, twin: -1, roadClass: roadClass, reversed: false))
            }
            if backward {
                let delay = profile == .car && signalNode[Int(a)] ? signalDelay : 0
                edges.append(Edge(from: b, to: a, length: length, seconds: base + delay, wayID: wayID, twin: fwd, roadClass: roadClass, reversed: true))
                if fwd >= 0 { edges[Int(fwd)].twin = Int32(edges.count - 1) }
            }
        }
        // 出邊（CSR）
        var counts = [Int32](repeating: 0, count: coordinates.count + 1)
        for e in edges { counts[Int(e.from) + 1] += 1 }
        for i in 0..<coordinates.count { counts[i + 1] += counts[i] }
        outStart = counts
        outEdges = [Int32](repeating: 0, count: edges.count)
        var fill = counts
        for (i, e) in edges.enumerated() {
            outEdges[Int(fill[Int(e.from)])] = Int32(i)
            fill[Int(e.from)] += 1
        }
        // 空間索引
        let lat0 = coordinates.isEmpty ? 0 : coordinates.reduce(0) { $0 + $1.latitude } / Double(coordinates.count)
        lonScale = Geo.metersPerDegreeLongitude(at: lat0)
        for (i, e) in edges.enumerated() {
            let a = coordinates[Int(e.from)], b = coordinates[Int(e.to)]
            let (x0, y0) = cell(a), (x1, y1) = cell(b)
            for x in min(x0, x1)...max(x0, x1) {
                for y in min(y0, y1)...max(y0, y1) { grid[key(x, y), default: []].append(Int32(i)) }
            }
        }
    }

    private func cell(_ c: Coordinate) -> (Int, Int) {
        (Int((c.longitude * lonScale / Self.cellSize).rounded(.down)), Int((c.latitude * Geo.metersPerDegreeLatitude / Self.cellSize).rounded(.down)))
    }

    private func key(_ x: Int, _ y: Int) -> Int64 { Int64(x) << 32 | Int64(UInt32(bitPattern: Int32(truncatingIfNeeded: y))) }

    public func coordinate(of position: EdgePosition) -> Coordinate {
        let e = edges[Int(position.edge)]
        return Geo.interpolate(coordinates[Int(e.from)], coordinates[Int(e.to)], position.fraction)
    }

    /// 半徑內的候選位置：每條路、每個方向只留最近的一段，依距離排序。`allowed` 之外的路不算。
    public func candidates(near p: Coordinate, radius: Double, limit: Int = 12, allowed: RoadClass.Mask = .all) -> [Candidate] {
        let (cx, cy) = cell(p)
        let r = Int((radius / Self.cellSize).rounded(.up))
        var best: [Int64: Candidate] = [:]
        var seen = Set<Int32>()
        for x in (cx - r)...(cx + r) {
            for y in (cy - r)...(cy + r) {
                guard let list = grid[key(x, y)] else { continue }
                for i in list where seen.insert(i).inserted {
                    let e = edges[Int(i)]
                    guard allowed.contains(e.roadClass) else { continue }
                    let (d, f) = Geo.project(p, onto: coordinates[Int(e.from)], coordinates[Int(e.to)])
                    guard d <= radius else { continue }
                    // 同一條路同方向只留最近的一段。
                    let directionKey = e.wayID &* 2 &+ (e.reversed ? 1 : 0)
                    if let old = best[directionKey], old.distance <= d { continue }
                    let position = EdgePosition(edge: i, fraction: f)
                    best[directionKey] = Candidate(position: position, coordinate: coordinate(of: position), distance: d)
                }
            }
        }
        return Array(best.values.sorted { $0.distance < $1.distance }.prefix(limit))
    }

    public func outgoing(_ node: Int32) -> ArraySlice<Int32> {
        outEdges[Int(outStart[Int(node)])..<Int(outStart[Int(node) + 1])]
    }
}

/// 有向邊上的位置。
public struct EdgePosition: Hashable, Sendable {
    public var edge: Int32
    public var fraction: Double
    public init(edge: Int32, fraction: Double) {
        self.edge = edge
        self.fraction = fraction
    }
}

public struct Candidate: Sendable {
    public var position: EdgePosition
    public var coordinate: Coordinate
    /// 與定位點的距離（公尺）。
    public var distance: Double
}

public enum RoadClass: UInt8, Sendable, CaseIterable {
    case motorway, trunk, primary, secondary, tertiary, minor, residential, service, track, path, steps
    // 軌道（`railway=*`）
    case rail, highSpeedRail, subway, lightRail, monorail, tram, funicular

    /// 只能步行的路（人行道、步道、階梯、室內通道、月台）。
    public var isFootPath: Bool { self == .path || self == .steps }

    /// 一組道路類型。
    public struct Mask: Sendable, Hashable {
        public var bits: UInt32
        public init(bits: UInt32) { self.bits = bits }
        public init(_ classes: some Sequence<RoadClass>) {
            bits = classes.reduce(0) { $0 | 1 << UInt32($1.rawValue) }
        }
        public static let all = Mask(bits: .max)
        public static let footPaths = Mask([.path, .steps])
        public func contains(_ c: RoadClass) -> Bool { bits & (1 << UInt32(c.rawValue)) != 0 }
    }
}

/// OSM 標籤 → 能不能走、方向、預估速度。
struct RoadRule {
    var forward = true
    var backward = true
    /// m/s
    var speed: Double
    var roadClass: RoadClass

    init?(tags: [String: String], profile: RoadProfile) {
        if profile == .rail {
            guard let rail = Self(railTags: tags) else { return nil }
            self = rail
            return
        }
        guard let highway = tags["highway"] else { return nil }
        let base = highway.hasSuffix("_link") ? String(highway.dropLast(5)) : highway
        let isLink = highway.hasSuffix("_link")
        func value(_ k: String) -> String? { tags[k]?.lowercased() }
        let no: Set<String> = ["no", "private_no", "use_sidepath"]
        let yes: Set<String> = ["yes", "designated", "permissive", "destination", "official"]

        switch base {
        case "motorway": roadClass = .motorway
        case "trunk": roadClass = .trunk
        case "primary": roadClass = .primary
        case "secondary": roadClass = .secondary
        case "tertiary": roadClass = .tertiary
        case "unclassified", "road", "busway": roadClass = .minor
        case "residential", "living_street": roadClass = .residential
        case "service": roadClass = .service
        case "track": roadClass = .track
        case "steps": roadClass = .steps
        default: roadClass = .path
        }

        switch profile {
        case .car:
            let carRoads: Set<String> = ["motorway", "trunk", "primary", "secondary", "tertiary", "unclassified",
                                         "residential", "living_street", "service", "road", "track"]
            guard carRoads.contains(base) else { return nil }
            if let v = value("motor_vehicle") ?? value("motorcar") ?? value("vehicle"), no.contains(v) { return nil }
            if let a = value("access"), a == "no", !(value("motor_vehicle").map(yes.contains) ?? false) { return nil }
            let kmh: Double
            switch base {
            case "motorway": kmh = isLink ? 50 : 90
            case "trunk": kmh = isLink ? 40 : 65
            case "primary": kmh = isLink ? 35 : 50
            case "secondary": kmh = isLink ? 30 : 42
            case "tertiary": kmh = isLink ? 25 : 36
            case "unclassified", "road": kmh = 30
            case "residential": kmh = 24
            case "living_street": kmh = 10
            case "service": kmh = value("service") == "parking_aisle" ? 8 : 15
            default: kmh = 12 // track
            }
            var limit = kmh
            if let tagged = Self.maxspeed(tags["maxspeed"]) { limit = min(max(tagged * 0.85, 5), kmh * 1.6) }
            speed = limit / 3.6
            let oneway = value("oneway")
            let roundabout = ["roundabout", "circular"].contains(value("junction") ?? "")
            if oneway == "-1" || oneway == "reverse" { forward = false }
            else if ["yes", "true", "1"].contains(oneway ?? "") || (oneway == nil && (roundabout || base == "motorway")) { backward = false }
        case .foot:
            guard base != "motorway", highway != "bridleway" || value("foot").map(yes.contains) == true else { return nil }
            if base == "busway" { return nil }
            if let f = value("foot"), no.contains(f) { return nil }
            if let a = value("access"), a == "no", !(value("foot").map(yes.contains) ?? false) { return nil }
            speed = (base == "steps" ? 2.2 : 4.8) / 3.6
        case .rail:
            return nil
        case .bike:
            guard base != "motorway", base != "busway" else { return nil }
            let pedestrianOnly: Set<String> = ["footway", "pedestrian", "steps", "corridor", "bridleway", "platform"]
            if pedestrianOnly.contains(base), !(value("bicycle").map(yes.contains) ?? false) { return nil }
            if let b = value("bicycle"), no.contains(b) { return nil }
            if let a = value("access"), a == "no", !(value("bicycle").map(yes.contains) ?? false) { return nil }
            switch base {
            case "cycleway": speed = 16 / 3.6
            case "path", "track", "footway", "pedestrian": speed = 11 / 3.6
            case "living_street", "service": speed = 12 / 3.6
            default: speed = 16 / 3.6
            }
            let oneway = value("oneway"), exempt = value("oneway:bicycle") == "no"
            let roundabout = ["roundabout", "circular"].contains(value("junction") ?? "")
            if !exempt {
                if oneway == "-1" || oneway == "reverse" { forward = false }
                else if ["yes", "true", "1"].contains(oneway ?? "") || (oneway == nil && roundabout) { backward = false }
            }
        }
    }

    /// 軌道：類型與預估速度（含停站的平均速度，不是最高速）。雙向。
    init?(railTags tags: [String: String]) {
        guard let railway = tags["railway"]?.lowercased() else { return nil }
        // 調車場的股道不是客運路線
        if tags["service"]?.lowercased() == "yard" { return nil }
        let kmh: Double
        switch railway {
        case "rail", "narrow_gauge":
            if tags["highspeed"]?.lowercased() == "yes" {
                roadClass = .highSpeedRail; kmh = 220
            } else {
                roadClass = .rail; kmh = railway == "rail" ? 75 : 55
            }
        case "subway": roadClass = .subway; kmh = 35
        case "light_rail": roadClass = .lightRail; kmh = 32
        case "monorail": roadClass = .monorail; kmh = 30
        case "tram": roadClass = .tram; kmh = 18
        case "funicular": roadClass = .funicular; kmh = 12
        default: return nil
        }
        var limit = kmh
        if let tagged = Self.maxspeed(tags["maxspeed"]) { limit = min(max(tagged * 0.8, 5), kmh * 1.5) }
        speed = limit / 3.6
    }

    /// "50"、"50 mph"、"JP:urban"（沒有數字就不用）。
    static func maxspeed(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        let digits = raw.prefix { $0.isNumber || $0 == "." }
        guard let v = Double(digits), v > 0 else { return nil }
        return raw.contains("mph") ? v * 1.609 : v
    }
}
