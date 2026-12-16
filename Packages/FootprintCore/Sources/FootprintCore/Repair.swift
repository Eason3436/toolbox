import Foundation

/// 修復設定。
public struct RepairOptions: Sendable, Hashable {
    public enum Spacing: Sendable, Hashable {
        /// 只放道路轉折點（交給匯入的 App 自己加密）。
        case corners
        /// 轉折點之外，每隔幾公尺再補一點。
        case every(Double)
    }

    /// 沒有時間軸活動資料時怎麼判斷交通方式。
    public enum Fallback: Sendable, Hashable {
        /// 依速度猜（慢＝步行，快＝汽機車）。
        case automatic
        case fixed(TravelMode)
        /// 不修。
        case skip
    }

    public var spacing: Spacing = .corners
    public var fallback: Fallback = .automatic
    /// 兩個原始點間隔超過這麼久就不補（秒）。
    public var maxGap: TimeInterval = 1800
    /// 活動類型機率低於這個就當作不確定。
    public var minimumProbability = 0.4
    /// 附近沒有路、或接不起來的離群點：放回推估路線上（標成低信心），否則留在原位。
    public var relocateOutliers = true

    public init() {}
}

/// 一個原始定位點的修復結果。時間永遠是原本的。
public struct AnchorResult: Sendable, Hashable {
    public enum Status: String, Sendable, Hashable {
        /// 沒動
        case unchanged
        /// 吸附到道路
        case snapped
        /// 離群點，放回推估路線上
        case relocated
        /// 使用者拖曳過
        case manual
    }

    public var point: TrackPoint
    public var corrected: Coordinate
    public var status: Status

    public var offset: Double { Geo.distance(point.coordinate, corrected) }
}

/// 相鄰兩個原始點之間的一段。
public struct LegResult: Sendable, Hashable {
    public enum Status: Sendable, Hashable {
        case repaired
        /// 有補上，但建議看一下。
        case lowConfidence(String)
        /// 保留原樣（直線），附原因。
        case unchanged(String)

        public var isRepaired: Bool {
            if case .unchanged = self { return false }
            return true
        }

        public var note: String? {
            switch self {
            case .repaired: return nil
            case .lowConfidence(let s), .unchanged(let s): return s
            }
        }
    }

    public var mode: TravelMode?
    public var status: Status
    /// 從起點（修正後）到終點（修正後）的道路幾何。
    public var geometry: [Coordinate]
    /// 沿著幾何累計的「預估」秒數（依道路類型與速限），用來在兩個原始時間之間分配時間。
    public var cumulativeSeconds: [Double]
    /// 手動加的經過點。
    public var vias: [Coordinate] = []
    public var isManual = false

    public var length: Double { Geo.length(geometry) }

    static func straight(_ a: Coordinate, _ b: Coordinate, mode: TravelMode?, reason: String) -> LegResult {
        LegResult(mode: mode, status: .unchanged(reason), geometry: [a, b], cumulativeSeconds: [0, 0])
    }
}

/// 一個 trkseg 的修復結果。
public struct SegmentResult: Sendable, Hashable {
    public var trackIndex: Int
    public var segmentIndex: Int
    public var anchors: [AnchorResult]
    /// `anchors.count - 1` 段。
    public var legs: [LegResult]
    /// 自動修復的結果（重設用）。
    public var automaticAnchors: [AnchorResult]
    public var automaticLegs: [LegResult]
}

/// 整份的修復結果。
public struct RepairResult: Sendable, Hashable {
    public var source: FootprintDocument
    public var segments: [SegmentResult]
    public var options: RepairOptions

    /// 修復後的足跡（原始點的時間字串不變）。
    public func output() -> FootprintDocument {
        var doc = source
        for s in segments {
            doc.tracks[s.trackIndex].segments[s.segmentIndex].points = points(of: s, spacing: options.spacing)
        }
        return doc
    }

    /// 修復後的所有點：原始點（位置可能修正）＋補上的點（時間依道路預估速度分配）。
    public func points(of s: SegmentResult, spacing: RepairOptions.Spacing) -> [TrackPoint] {
        var out: [TrackPoint] = []
        for (i, anchor) in s.anchors.enumerated() {
            var p = anchor.point
            if anchor.status != .unchanged, Geo.distance(anchor.corrected, p.coordinate) > 0.05 {
                p.originalCoordinate = p.coordinate
                p.coordinate = anchor.corrected
            }
            p.isManual = anchor.status == .manual
            out.append(p)
            guard i < s.legs.count else { continue }
            let leg = s.legs[i]
            guard leg.status.isRepaired else { continue }
            let next = s.anchors[i + 1].point
            out += RepairResult.inferredPoints(leg: leg, from: anchor.point.time, to: next.time, spacing: spacing)
        }
        return out
    }

    /// 在兩個原始時間之間，依道路預估秒數的比例分配時間（不是平均分配）。整數秒、嚴格遞增。
    static func inferredPoints(leg: LegResult, from ta: Date, to tb: Date, spacing: RepairOptions.Spacing) -> [TrackPoint] {
        let g = leg.geometry, cs = leg.cumulativeSeconds
        guard g.count > 2 || (g.count == 2 && spacing != .corners), let total = cs.last, total > 0, g.count == cs.count else { return [] }
        let span = tb.timeIntervalSince(ta)
        guard span > 1 else { return [] }
        // 轉折點：去掉幾乎共線的 OSM 節點。
        let keep = Geo.simplifyIndices(g, tolerance: 1.0)
        var samples: [(Coordinate, Double)] = []
        for (n, k) in keep.enumerated() {
            if n > 0, case .every(let step) = spacing, step > 0 {
                // 前一個保留點到這個點之間，每 step 公尺補一點。
                let k0 = keep[n - 1]
                var acc = 0.0
                var target = step
                for j in k0..<k {
                    let d = Geo.distance(g[j], g[j + 1])
                    while target < acc + d - 0.5 {
                        let f = (target - acc) / d
                        samples.append((Geo.interpolate(g[j], g[j + 1], f), cs[j] + f * (cs[j + 1] - cs[j])))
                        target += step
                    }
                    acc += d
                }
            }
            if n > 0 && n < keep.count - 1 { samples.append((g[k], cs[k])) }
        }
        var out: [TrackPoint] = []
        var last = ta.timeIntervalSince1970
        let end = tb.timeIntervalSince1970
        for (c, s) in samples {
            let t = (ta.timeIntervalSince1970 + span * s / total).rounded()
            guard t > last, t < end else { continue }
            last = t
            out.append(TrackPoint(coordinate: c, time: Date(timeIntervalSince1970: t), kind: .inferred))
        }
        return out
    }

    // MARK: 統計

    public struct Report: Sendable, Hashable {
        public var anchors = 0
        public var snapped = 0
        public var relocated = 0
        public var manual = 0
        public var legs = 0
        public var repairedLegs = 0
        public var lowConfidenceLegs = 0
        public var unchangedLegs = 0
        public var inferredPoints = 0
        public var medianOffset = 0.0
        public var reasons: [String: Int] = [:]
    }

    public var report: Report {
        var r = Report()
        var offsets: [Double] = []
        for s in segments {
            r.anchors += s.anchors.count
            for a in s.anchors {
                switch a.status {
                case .snapped: r.snapped += 1; offsets.append(a.offset)
                case .relocated: r.relocated += 1
                case .manual: r.manual += 1
                case .unchanged: break
                }
            }
            for leg in s.legs {
                r.legs += 1
                switch leg.status {
                case .repaired: r.repairedLegs += 1
                case .lowConfidence(let why): r.lowConfidenceLegs += 1; r.reasons[why, default: 0] += 1
                case .unchanged(let why): r.unchangedLegs += 1; r.reasons[why, default: 0] += 1
                }
            }
            r.inferredPoints += points(of: s, spacing: options.spacing).filter { $0.kind == .inferred }.count
        }
        offsets.sort()
        if !offsets.isEmpty { r.medianOffset = offsets[offsets.count / 2] }
        return r
    }

    /// 需要確認的段落（低信心、沒修的移動段）。
    public var issues: [(segment: Int, leg: Int, note: String)] {
        var list: [(Int, Int, String)] = []
        for (si, s) in segments.enumerated() {
            for (li, leg) in s.legs.enumerated() {
                if case .lowConfidence(let why) = leg.status { list.append((si, li, why)) }
            }
        }
        return list
    }
}

/// 修復引擎：持有各交通方式的路網。一次只給一個執行緒用（可以在背景建好再交給主執行緒）。
public final class RepairEngine: @unchecked Sendable {
    public let networks: [RoadProfile: RoadNetwork]
    private var routers: [RoadProfile: Router] = [:]
    /// 開發調參用（nil = 預設值）。
    public var tuning: (base: Double, factor: Double)?
    public var skipPenalty: Double?
    /// 見 `Router.distanceWeight`。
    public var distanceWeight: Float = 0.8 { didSet { routers.values.forEach { $0.distanceWeight = distanceWeight } } }

    public init(extract: OSMExtract, profiles: Set<RoadProfile> = Set(RoadProfile.allCases),
                signalDelay: Float = RoadNetwork.signalDelay) {
        var n: [RoadProfile: RoadNetwork] = [:]
        for p in profiles { n[p] = RoadNetwork(extract: extract, profile: p, signalDelay: signalDelay) }
        networks = n
    }

    public init(networks: [RoadProfile: RoadNetwork]) { self.networks = networks }

    /// 這份足跡會用到哪些路網（活動類型＋沒有活動時的判斷方式）。
    public static func profiles(for document: FootprintDocument, options: RepairOptions) -> Set<RoadProfile> {
        if !document.activities.isEmpty {
            return Set(document.activities.compactMap { $0.mode.profile })
        }
        switch options.fallback {
        case .automatic: return [.car, .foot]
        case .fixed(let m): return m.profile.map { [$0] } ?? []
        case .skip: return []
        }
    }

    /// 路網總共有幾條邊（判斷 OSM 檔有沒有涵蓋足跡用）。
    public var edgeCount: Int { networks.values.reduce(0) { $0 + $1.edges.count } }

    func router(_ p: RoadProfile) -> Router? {
        if let r = routers[p] { return r }
        guard let net = networks[p], !net.isEmpty else { return nil }
        let r = Router(network: net)
        r.distanceWeight = distanceWeight
        routers[p] = r
        return r
    }

    // MARK: 自動修復

    public func repair(_ document: FootprintDocument, options: RepairOptions = RepairOptions(),
                       isCancelled: (() -> Bool)? = nil) -> RepairResult {
        var segments: [SegmentResult] = []
        for (ti, track) in document.tracks.enumerated() {
            for (si, segment) in track.segments.enumerated() {
                if isCancelled?() == true { break }
                // 重新修復自己匯出的檔案時，只拿原始點。
                let originals = segment.points.filter { $0.kind == .original }.map { p -> TrackPoint in
                    var q = p
                    if let o = p.originalCoordinate { q.coordinate = o; q.originalCoordinate = nil }
                    q.isManual = false
                    return q
                }
                guard !originals.isEmpty else { continue }
                var s = repairSegment(originals, activities: document.activities, options: options)
                s.trackIndex = ti; s.segmentIndex = si
                segments.append(s)
            }
        }
        return RepairResult(source: document, segments: segments, options: options)
    }

    func mode(from a: TrackPoint, to b: TrackPoint, activities: [Activity], options: RepairOptions) -> (TravelMode?, String?) {
        let ta = a.time.timeIntervalSince1970, tb = b.time.timeIntervalSince1970
        if !activities.isEmpty {
            let mid = (ta + tb) / 2
            let hits = activities.filter {
                let s = $0.start.timeIntervalSince1970, e = $0.end.timeIntervalSince1970
                return s - 60 <= ta && tb <= e + 60 && s <= mid && mid <= e
            }
            guard let best = hits.max(by: { $0.probability < $1.probability }) else {
                return (nil, "這段時間沒有移動紀錄（可能在停留）")
            }
            if best.probability < options.minimumProbability { return (best.mode, "交通方式不確定") }
            return (best.mode, nil)
        }
        switch options.fallback {
        case .skip: return (nil, "沒有交通方式資料")
        case .fixed(let m): return (m, nil)
        case .automatic:
            let v = Geo.distance(a.coordinate, b.coordinate) / max(1, tb - ta)
            if v > 70 { return (.flying, nil) }
            return (v < 2.0 ? .walking : .car, nil)
        }
    }

    func repairSegment(_ points: [TrackPoint], activities: [Activity], options: RepairOptions) -> SegmentResult {
        let n = points.count
        var anchors = points.map { AnchorResult(point: $0, corrected: $0.coordinate, status: .unchanged) }
        var legs: [LegResult] = []
        var profiles: [RoadProfile?] = []
        for k in 0..<max(0, n - 1) {
            let a = points[k], b = points[k + 1]
            let dt = b.time.timeIntervalSince(a.time)
            let (mode, problem) = mode(from: a, to: b, activities: activities, options: options)
            var reason = problem
            if reason == nil {
                if dt <= 0 { reason = "時間重複或倒序" }
                else if dt > options.maxGap { reason = "間隔太久（\(Int(dt / 60)) 分鐘）" }
                else if let m = mode, m.profile == nil { reason = "\(m.label)（不在道路上，不修）" }
                else if let m = mode, let p = m.profile, router(p) == nil { reason = "沒有\(p.label)路網" }
            }
            legs.append(.straight(a.coordinate, b.coordinate, mode: mode, reason: reason ?? ""))
            profiles.append(reason == nil ? mode?.profile : nil)
        }

        // 同一種路網、連續的段落一起匹配。
        var k = 0
        while k < legs.count {
            guard let profile = profiles[k] else { k += 1; continue }
            var end = k
            while end + 1 < legs.count, profiles[end + 1] == profile { end += 1 }
            matchRun(points: points, first: k, last: end + 1, profile: profile, anchors: &anchors, legs: &legs, options: options)
            k = end + 1
        }
        // 沒修到的段：幾何跟著修正後的端點。
        for i in legs.indices where !legs[i].status.isRepaired {
            legs[i].geometry = [anchors[i].corrected, anchors[i + 1].corrected]
            if case .unchanged(let why) = legs[i].status, why.isEmpty { legs[i].status = .unchanged("路網上接不起來") }
        }
        return SegmentResult(trackIndex: 0, segmentIndex: 0, anchors: anchors, legs: legs,
                             automaticAnchors: anchors, automaticLegs: legs)
    }

    /// 匹配點 first…last（含），寫回 anchors 與 legs[first..<last]。
    func matchRun(points: [TrackPoint], first: Int, last: Int, profile: RoadProfile,
                  anchors: inout [AnchorResult], legs: inout [LegResult], options: RepairOptions) {
        guard let router = router(profile) else { return }
        var params = MapMatcher.Parameters.defaults(for: profile)
        if let tune = tuning { params.betaBase = tune.base; params.betaFactor = tune.factor }
        if let skipPenalty { params.skipPenalty = skipPenalty }
        let matcher = MapMatcher(router: router, parameters: params)
        let obs = points[first...last].map { MapMatcher.Observation(coordinate: $0.coordinate, time: $0.time) }
        let match = matcher.match(obs)
        let maxSpeed: Double = profile == .car ? 50 : (profile == .bike ? 15 : 4.5)

        func setAnchor(_ i: Int, _ c: Coordinate, _ status: AnchorResult.Status) {
            // 跟前一段共用的點，以先修的為準。
            guard anchors[i].status == .unchanged else { return }
            anchors[i].corrected = c
            anchors[i].status = status == .snapped && Geo.distance(c, points[i].coordinate) < 0.5 ? .unchanged : status
        }

        for (local, choice) in match.choices.enumerated() {
            if let c = choice { setAnchor(first + local, c.coordinate, .snapped) }
        }
        // 每一段連起來的區間：local i → j，中間的是離群點。
        for (i, value) in match.paths.sorted(by: { $0.key < $1.key }) {
            let j = value.next
            let path = value.path
            let gi = first + i, gj = first + j
            let ta = points[gi].time.timeIntervalSince1970, tb = points[gj].time.timeIntervalSince1970
            // 中間的離群點放回路線上（依時間比例找位置）。
            var cuts: [(index: Int, seconds: Double)] = []
            if j > i + 1 {
                guard options.relocateOutliers else { continue }
                for x in (gi + 1)..<gj {
                    let f = (points[x].time.timeIntervalSince1970 - ta) / max(1, tb - ta)
                    cuts.append((x, f * path.seconds))
                }
            }
            var pieces: [(Int, Int, RoutePath)] = []
            var rest = path
            var startIndex = gi
            var consumed = 0.0
            for cut in cuts {
                let (left, right) = Self.split(rest, at: cut.seconds - consumed)
                consumed = cut.seconds
                pieces.append((startIndex, cut.index, left))
                setAnchor(cut.index, left.coordinates.last!, .relocated)
                rest = right
                startIndex = cut.index
            }
            pieces.append((startIndex, gj, rest))

            for (a, b, piece) in pieces {
                var geometry = piece.coordinates
                geometry[0] = anchors[a].corrected
                geometry[geometry.count - 1] = anchors[b].corrected
                let dt = points[b].time.timeIntervalSince(points[a].time)
                let straight = Geo.distance(points[a].coordinate, points[b].coordinate)
                var leg = LegResult(mode: legs[a].mode, status: .repaired, geometry: geometry, cumulativeSeconds: piece.cumulativeSeconds)
                let speed = piece.meters / (dt + 30)
                if speed > maxSpeed {
                    leg = .straight(anchors[a].corrected, anchors[b].corrected, mode: legs[a].mode,
                                    reason: "速度不合理（約 \(Int(speed * 3.6)) km/h）")
                } else if piece.meters > 2.5 * straight + 400 {
                    leg = .straight(anchors[a].corrected, anchors[b].corrected, mode: legs[a].mode, reason: "路線比直線遠太多")
                } else if anchors[a].status == .relocated || anchors[b].status == .relocated {
                    leg.status = .lowConfidence("離群點已放回推估路線上")
                } else if piece.meters > 1.6 * straight + 200 {
                    leg.status = .lowConfidence("繞路較多，請確認")
                } else if anchors[a].offset > params.radius * 0.75 || anchors[b].offset > params.radius * 0.75 {
                    leg.status = .lowConfidence("定位點離道路較遠")
                }
                legs[a] = leg
            }
        }
    }

    /// 在預估秒數 s 處切開路徑。
    static func split(_ path: RoutePath, at s: Double) -> (RoutePath, RoutePath) {
        let cs = path.cumulativeSeconds, cm = path.cumulativeMeters, g = path.coordinates
        let target = max(0, min(s, path.seconds))
        var k = 0
        while k < cs.count - 2 && cs[k + 1] < target { k += 1 }
        let span = cs[k + 1] - cs[k]
        let f = span > 0 ? (target - cs[k]) / span : 0
        let p = Geo.interpolate(g[k], g[k + 1], f)
        let m = cm[k] + f * (cm[k + 1] - cm[k])
        let left = RoutePath(coordinates: Array(g[0...k]) + [p], cumulativeSeconds: Array(cs[0...k]) + [target],
                             cumulativeMeters: Array(cm[0...k]) + [m], edges: path.edges)
        let right = RoutePath(coordinates: [p] + Array(g[(k + 1)...]),
                              cumulativeSeconds: [0] + cs[(k + 1)...].map { $0 - target },
                              cumulativeMeters: [0] + cm[(k + 1)...].map { $0 - m }, edges: path.edges)
        return (left, right)
    }

    // MARK: 手動修正

    /// 把一個原始點拖到新位置（時間不變），前後兩段重新找路。
    public func moveAnchor(_ result: inout RepairResult, segment s: Int, anchor i: Int, to c: Coordinate) {
        result.segments[s].anchors[i].corrected = c
        result.segments[s].anchors[i].status = .manual
        if i > 0 { reroute(&result, segment: s, leg: i - 1) }
        if i < result.segments[s].legs.count { reroute(&result, segment: s, leg: i) }
    }

    /// 拖曳路線上的點：在這段加一個經過點，重新找路。`near` 是拖曳開始的位置，用來決定經過點的順序。
    public func addVia(_ result: inout RepairResult, segment s: Int, leg k: Int, near: Coordinate, to c: Coordinate) {
        var leg = result.segments[s].legs[k]
        let g = leg.geometry
        func along(_ p: Coordinate) -> Double {
            var best = (Double.infinity, 0.0)
            var acc = 0.0
            for (a, b) in zip(g, g.dropFirst()) {
                let (d, f) = Geo.project(p, onto: a, b)
                let len = Geo.distance(a, b)
                if d < best.0 { best = (d, acc + f * len) }
                acc += len
            }
            return best.1
        }
        let position = along(near)
        let index = leg.vias.firstIndex { along($0) > position } ?? leg.vias.count
        leg.vias.insert(c, at: index)
        result.segments[s].legs[k] = leg
        reroute(&result, segment: s, leg: k)
    }

    /// 這段保留原樣（直線）。
    public func keepStraight(_ result: inout RepairResult, segment s: Int, leg k: Int) {
        let seg = result.segments[s]
        var leg = LegResult.straight(seg.anchors[k].corrected, seg.anchors[k + 1].corrected,
                                     mode: seg.legs[k].mode, reason: "手動保留原樣")
        leg.isManual = true
        result.segments[s].legs[k] = leg
    }

    /// 這段回到自動修復的結果。
    public func resetLeg(_ result: inout RepairResult, segment s: Int, leg k: Int) {
        let seg = result.segments[s]
        result.segments[s].legs[k] = seg.automaticLegs[k]
        if seg.anchors[k].status == .manual || seg.anchors[k + 1].status == .manual {
            // 兩端被拖過，自動結果的端點對不上：保留手動位置、重新找路。
            reroute(&result, segment: s, leg: k)
        }
    }

    /// 整段（一個 trkseg）回到自動修復的結果。
    public func resetSegment(_ result: inout RepairResult, segment s: Int) {
        result.segments[s].anchors = result.segments[s].automaticAnchors
        result.segments[s].legs = result.segments[s].automaticLegs
    }

    /// 經過端點與經過點重新找路（手動修正用）。
    public func reroute(_ result: inout RepairResult, segment s: Int, leg k: Int) {
        let seg = result.segments[s]
        var leg = seg.legs[k]
        let a = seg.anchors[k], b = seg.anchors[k + 1]
        let stops = [a.corrected] + leg.vias + [b.corrected]
        let profile = leg.mode?.profile ?? .car
        var geometry: [Coordinate] = [a.corrected]
        var seconds: [Double] = [0]
        var allRouted = true
        let router = router(profile)
        for (p, q) in zip(stops, stops.dropFirst()) {
            var piece: RoutePath?
            if let router, let ca = router.network.candidates(near: p, radius: 80, limit: 1).first,
               let cb = router.network.candidates(near: q, radius: 80, limit: 1).first {
                let straight = Geo.distance(p, q)
                piece = router.path(from: ca.position, to: cb.position, maxSeconds: 3600, maxMeters: 5 * straight + 3000)
            }
            if let piece, piece.coordinates.count >= 2 {
                let base = seconds.last!
                var coords = piece.coordinates
                coords[0] = p; coords[coords.count - 1] = q
                geometry += coords.dropFirst()
                seconds += piece.cumulativeSeconds.dropFirst().map { base + $0 }
            } else {
                allRouted = false
                // 找不到路：用直線，時間依步行／車速估一個比例。
                let speed: Double = profile == .foot ? 1.3 : (profile == .bike ? 4.4 : 8)
                geometry.append(q)
                seconds.append(seconds.last! + Geo.distance(p, q) / speed)
            }
        }
        leg.geometry = geometry
        leg.cumulativeSeconds = seconds
        leg.isManual = true
        leg.status = allRouted ? .repaired : .lowConfidence("有一部分找不到道路，用直線連接")
        if seconds.last ?? 0 <= 0 { leg.status = .unchanged("手動修正後沒有移動") }
        result.segments[s].legs[k] = leg
    }
}
