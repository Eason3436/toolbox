import Foundation

/// 修復引擎：持有各交通方式的路網（道路、軌道）與航廈／車站範圍。
/// 一次只給一個執行緒用（可以在背景建好再交給主執行緒）。
// @unchecked：`routers` 快取與 Router 內部的陣列都會被改，靠「同時只有一個執行緒使用」保護（App 在背景建好、修完，
// 之後只在主執行緒做手動修正），不跨執行緒共用。
public final class RepairEngine: @unchecked Sendable {
    public let networks: [RoadProfile: RoadNetwork]
    /// 航廈、機場、車站、廣場範圍：裡面的步行點只吸附人行步道，不吸到汽車道路。
    public let areas: AreaIndex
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
        areas = AreaIndex(extract: extract)
    }

    public init(networks: [RoadProfile: RoadNetwork], areas: AreaIndex = AreaIndex()) {
        self.networks = networks
        self.areas = areas
    }

    /// 要建哪些路網。使用者之後可以逐段改交通方式，所以全部都建（自行車只有用得到時才建，省時間）。
    public static func profiles(for document: FootprintDocument, options: RepairOptions) -> Set<RoadProfile> {
        var set: Set<RoadProfile> = [.car, .foot, .rail]
        if document.activities.contains(where: { $0.mode.profile == .bike }) { set.insert(.bike) }
        if case .fixed(let m) = options.fallback, let p = m.profile { set.insert(p) }
        return set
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

    // MARK: 交通方式

    /// 一段的交通方式與不修的原因。
    struct LegPlan {
        var mode: TravelMode?
        var origin: LegResult.ModeOrigin
        var problem: String?
    }

    func plan(from a: TrackPoint, to b: TrackPoint, activities: [Activity], options: RepairOptions,
              override: TravelMode? = nil) -> LegPlan {
        let ta = a.time.timeIntervalSince1970, tb = b.time.timeIntervalSince1970
        var p = LegPlan(mode: nil, origin: .none, problem: nil)
        if let override {
            p.mode = override; p.origin = .user
        } else if !activities.isEmpty {
            let mid = (ta + tb) / 2
            let hits = activities.filter {
                let s = $0.start.timeIntervalSince1970, e = $0.end.timeIntervalSince1970
                return s - 60 <= ta && tb <= e + 60 && s <= mid && mid <= e
            }
            if let best = hits.max(by: { $0.probability < $1.probability }) {
                p.mode = best.mode; p.origin = .activity
                if best.probability < options.minimumProbability { p.problem = "交通方式不確定（\(best.mode.label)）" }
            } else {
                p.problem = "這段時間沒有移動紀錄（可能在停留）"
            }
        } else {
            switch options.fallback {
            case .skip: p.problem = "沒有交通方式資料"
            case .fixed(let m): p.mode = m; p.origin = .user
            case .automatic: p.mode = inferMode(from: a, to: b); p.origin = .inferred
            }
        }
        guard p.problem == nil else { return p }
        let dt = tb - ta
        if dt <= 0 {
            p.problem = "時間重複或倒序"
        } else if let m = p.mode, m.profile == nil {
            p.problem = "\(m.label)：沒有對應的路網，保留原軌跡"
        } else if dt > (p.origin == .inferred ? options.maxGap : options.maxKnownModeGap) {
            p.problem = "間隔太久（\(Int(dt / 60)) 分鐘）"
        } else if let prof = p.mode?.profile, router(prof) == nil {
            p.problem = "沒有\(prof.label)路網"
        }
        return p
    }

    /// 沒有活動資料時，依速度與附近有沒有軌道推測。推測結果會標成「依速度推測」，使用者可以逐段改。
    func inferMode(from a: TrackPoint, to b: TrackPoint) -> TravelMode {
        let dt = max(1, b.time.timeIntervalSince(a.time))
        let v = Geo.distance(a.coordinate, b.coordinate) / dt
        if v > 70 { return .flying }
        if v < 2.2 { return .walking }
        // 兩端都在軌道旁，而且快到不像開車、或附近根本沒有道路：當作搭火車。
        if v >= 8, let rail = networks[.rail], !rail.isEmpty {
            let nearRail = [a, b].allSatisfy { !rail.candidates(near: $0.coordinate, radius: 100, limit: 1).isEmpty }
            if nearRail {
                let roadFar = networks[.car].map { net in
                    [a, b].contains { net.candidates(near: $0.coordinate, radius: 150, limit: 1).isEmpty }
                } ?? true
                if v > 36 || roadFar { return .train }
            }
        }
        return .car
    }

    /// 同一種路網（軌道再細分交通方式）連續的段一起匹配。
    static func runKey(_ mode: TravelMode) -> String {
        guard let p = mode.profile else { return mode.rawValue }
        return p == .rail ? "rail:" + mode.rawValue : p.rawValue
    }

    // MARK: 一個 trkseg

    func repairSegment(_ points: [TrackPoint], activities: [Activity], options: RepairOptions) -> SegmentResult {
        let n = points.count
        var anchors = points.map {
            AnchorResult(point: $0, corrected: $0.coordinate, status: .unchanged, area: areas.kind(at: $0.coordinate))
        }
        let plans = (0..<max(0, n - 1)).map { plan(from: points[$0], to: points[$0 + 1], activities: activities, options: options) }
        var legs: [LegResult] = plans.enumerated().map { k, p in
            .straight(points[k].coordinate, points[k + 1].coordinate, mode: p.mode, origin: p.origin, reason: p.problem ?? "")
        }
        solve(points: points, plans: plans, range: 0..<legs.count, anchors: &anchors, legs: &legs, options: options)
        Self.finish(anchors: &anchors, legs: &legs)
        return SegmentResult(trackIndex: 0, segmentIndex: 0, anchors: anchors, legs: legs,
                             automaticAnchors: anchors, automaticLegs: legs)
    }

    /// 匹配 `range` 裡的段（plans 以整個 trkseg 的段索引）。
    func solve(points: [TrackPoint], plans: [LegPlan], range: Range<Int>,
               anchors: inout [AnchorResult], legs: inout [LegResult], options: RepairOptions) {
        var k = range.lowerBound
        while k < range.upperBound {
            guard plans[k].problem == nil, let mode = plans[k].mode, mode.profile != nil else { k += 1; continue }
            let key = Self.runKey(mode)
            var end = k
            while end + 1 < range.upperBound, plans[end + 1].problem == nil, let next = plans[end + 1].mode, Self.runKey(next) == key {
                end += 1
            }
            matchRun(points: points, first: k, last: end + 1, mode: mode, anchors: &anchors, legs: &legs, options: options)
            k = end + 1
        }
    }

    /// 收尾：前後都沒修好的吸附點放回原位（單獨吸過去沒有意義，也可能是室內被吸到馬路）；
    /// 沒修的段，幾何跟著修正後的端點。
    static func finish(anchors: inout [AnchorResult], legs: inout [LegResult]) {
        for i in anchors.indices where anchors[i].status == .snapped {
            let before = i == 0 || !legs[i - 1].status.isRepaired
            let after = i >= legs.count || !legs[i].status.isRepaired
            if before && after {
                anchors[i].corrected = anchors[i].point.coordinate
                anchors[i].status = .unchanged
            }
        }
        for i in legs.indices where !legs[i].status.isRepaired {
            legs[i].geometry = [anchors[i].corrected, anchors[i + 1].corrected]
            legs[i].cumulativeSeconds = [0, 0]
            legs[i].source = nil
            if case .unchanged(let why) = legs[i].status, why.isEmpty { legs[i].status = .unchanged("路網上接不起來") }
        }
    }

    // MARK: 匹配

    /// 繞路多少算不合理：(倍數, 加上公尺)。超過 reject 保留原樣，超過 low 標低信心。
    static func detourLimits(_ p: RoadProfile) -> (reject: (Double, Double), low: (Double, Double)) {
        switch p {
        case .car: return ((2.5, 400), (1.6, 200))
        case .bike: return ((2.2, 300), (1.5, 150))
        case .foot: return ((2.0, 150), (1.4, 80))
        case .rail: return ((2.5, 3000), (1.8, 1000))
        }
    }

    static func networkLabel(_ mode: TravelMode) -> String {
        switch mode.profile {
        case .foot: return "步行路網"
        case .bike: return "自行車可走的路"
        case .rail: return "\(mode.label)軌道"
        default: return "道路"
        }
    }

    /// 跳過的點是雜訊嗎：車輛、軌道一定在路網上，離開路網就是定位誤差；
    /// 步行可能真的在路網外（室內、車站、廣場），只有「過去再回來」快到不合理才算雜訊。
    static func isNoise(_ a: TrackPoint, _ x: TrackPoint, _ b: TrackPoint, mode: TravelMode) -> Bool {
        guard mode.profile == .foot else { return true }
        let via = Geo.distance(a.coordinate, x.coordinate) + Geo.distance(x.coordinate, b.coordinate)
        return via / max(1, b.time.timeIntervalSince(a.time)) > 2.5 * mode.maxSpeed
    }

    /// 匹配點 first…last（含），寫回 anchors 與 legs[first..<last]。
    func matchRun(points: [TrackPoint], first: Int, last: Int, mode: TravelMode,
                  anchors: inout [AnchorResult], legs: inout [LegResult], options: RepairOptions) {
        guard let profile = mode.profile, let router = router(profile) else { return }
        router.setClassWeights(mode.railWeights)
        var params = MapMatcher.Parameters.defaults(for: mode)
        if let tune = tuning { params.betaBase = tune.base; params.betaFactor = tune.factor }
        if let skipPenalty { params.skipPenalty = skipPenalty }
        let areas = self.areas
        let restriction: ((Coordinate) -> RoadClass.Mask)? = profile == .foot && areas.count > 0
            ? { areas.kind(at: $0) == nil ? .all : .footPaths } : nil
        let matcher = MapMatcher(router: router, parameters: params, allowedAt: restriction)
        let obs = points[first...last].map { MapMatcher.Observation(coordinate: $0.coordinate, time: $0.time) }
        let match = matcher.match(obs)
        let source: RouteSource = profile == .rail ? .osmRail : .osmRoad
        let limits = Self.detourLimits(profile)

        func setAnchor(_ i: Int, _ c: Coordinate, _ status: AnchorResult.Status) {
            // 跟前一段共用的點，以先修的為準。
            guard anchors[i].status == .unchanged else { return }
            anchors[i].corrected = c
            anchors[i].status = status == .snapped && Geo.distance(c, points[i].coordinate) < 0.5 ? .unchanged : status
        }

        for (local, choice) in match.choices.enumerated() {
            if let c = choice { setAnchor(first + local, c.coordinate, .snapped) }
        }
        // 每一段連起來的區間：local i → j，中間的是跳過的點。
        for (i, value) in match.paths.sorted(by: { $0.key < $1.key }) {
            let j = value.next
            let path = value.path
            let gi = first + i, gj = first + j
            let ta = points[gi].time.timeIntervalSince1970, tb = points[gj].time.timeIntervalSince1970
            var cuts: [(index: Int, seconds: Double)] = []
            if j > i + 1 {
                let skipped = (gi + 1)..<gj
                if let real = skipped.first(where: { !Self.isNoise(points[gi], points[$0], points[gj], mode: legs[gi].mode ?? mode) }) {
                    // 真的走到路網外：不捏造路線，整段保留原軌跡。
                    let place = anchors[real].area.map { "（\($0.label)內）" } ?? "（可能在室內或廣場）"
                    for k in gi..<gj {
                        legs[k] = .straight(points[k].coordinate, points[k + 1].coordinate, mode: legs[k].mode, origin: legs[k].modeOrigin,
                                            reason: "附近沒有可用的\(Self.networkLabel(mode))\(place)，保留原軌跡")
                    }
                    continue
                }
                guard options.relocateOutliers else { continue }
                for x in skipped {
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
                if let end = left.coordinates.last { setAnchor(cut.index, end, .relocated) }
                rest = right
                startIndex = cut.index
            }
            pieces.append((startIndex, gj, rest))

            for (a, b, piece) in pieces {
                let legMode = legs[a].mode ?? mode
                var geometry = piece.coordinates
                geometry[0] = anchors[a].corrected
                geometry[geometry.count - 1] = anchors[b].corrected
                let dt = points[b].time.timeIntervalSince(points[a].time)
                let straight = Geo.distance(points[a].coordinate, points[b].coordinate)
                func raw(_ why: String) -> LegResult {
                    .straight(anchors[a].corrected, anchors[b].corrected, mode: legs[a].mode, origin: legs[a].modeOrigin, reason: why)
                }
                var leg = LegResult(mode: legs[a].mode, modeOrigin: legs[a].modeOrigin, status: .repaired,
                                    geometry: geometry, cumulativeSeconds: piece.cumulativeSeconds, source: source)
                let speed = piece.meters / (dt + 30)
                if speed > legMode.maxSpeed {
                    leg = raw("速度不合理（約 \(Int(speed * 3.6)) km/h）")
                } else if piece.meters > limits.reject.0 * straight + limits.reject.1 {
                    leg = raw("路線比直線遠太多")
                } else if anchors[a].status == .relocated || anchors[b].status == .relocated {
                    leg.status = .lowConfidence("離群點已放回推估路線上")
                } else if piece.meters > limits.low.0 * straight + limits.low.1 {
                    leg.status = .lowConfidence("繞路較多，請確認")
                } else if anchors[a].offset > params.radius * 0.75 || anchors[b].offset > params.radius * 0.75 {
                    leg.status = .lowConfidence("定位點離\(Self.networkLabel(legMode))較遠")
                }
                legs[a] = leg
            }
        }
        // 附近根本沒有對應路網的點：說清楚為什麼沒修。
        for k in first..<last where !legs[k].status.isRepaired && legs[k].status.note?.isEmpty != false {
            let lonely = [k, k + 1].first { !match.hasCandidates[$0 - first] }
            guard let lonely else { continue }
            let place = anchors[lonely].area.map { "（\($0.label)內）" } ?? ""
            legs[k].status = .unchanged("附近沒有可用的\(Self.networkLabel(legs[k].mode ?? mode))\(place)，保留原軌跡")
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
}
