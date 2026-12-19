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
    /// 交通方式是依速度猜的：兩個原始點間隔超過這麼久就不補（秒）。
    public var maxGap: TimeInterval = 1800
    /// 交通方式有根據（時間軸活動、使用者指定）：時間軸常常整段只剩頭尾兩點，允許較長的間隔。
    public var maxKnownModeGap: TimeInterval = RepairOptions.maxActivityGap
    public static let maxActivityGap: TimeInterval = 6 * 3600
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
    /// 這個點在航廈、車站、機場或廣場範圍裡（步行只吸附人行步道）。
    public var area: OSMArea.Kind?

    public init(point: TrackPoint, corrected: Coordinate, status: Status, area: OSMArea.Kind? = nil) {
        self.point = point
        self.corrected = corrected
        self.status = status
        self.area = area
    }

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

    /// 交通方式是怎麼決定的。
    public enum ModeOrigin: String, Sendable, Hashable {
        /// 時間軸的活動類型
        case activity
        /// 依速度與附近的路網推測
        case inferred
        /// 使用者指定（設定裡的「都當…」或逐段改）
        case user
        /// 不知道
        case none

        public var label: String {
            switch self {
            case .activity: return "時間軸"
            case .inferred: return "依速度推測"
            case .user: return "手動指定"
            case .none: return "未知"
            }
        }
    }

    public var mode: TravelMode?
    public var modeOrigin: ModeOrigin = .none
    public var status: Status
    /// 從起點（修正後）到終點（修正後）的道路幾何。
    public var geometry: [Coordinate]
    /// 沿著幾何累計的「預估」秒數（依道路類型與速限），用來在兩個原始時間之間分配時間。
    public var cumulativeSeconds: [Double]
    /// 手動加的經過點（控制點）。
    public var vias: [Coordinate] = []
    public var isManual = false
    /// 補上的路線從哪裡來（沒修的段是 nil）。
    public var source: RouteSource?

    public init(mode: TravelMode?, modeOrigin: ModeOrigin = .none, status: Status, geometry: [Coordinate],
                cumulativeSeconds: [Double], source: RouteSource? = nil) {
        self.mode = mode
        self.modeOrigin = modeOrigin
        self.status = status
        self.geometry = geometry
        self.cumulativeSeconds = cumulativeSeconds
        self.source = source
    }

    public var length: Double { Geo.length(geometry) }

    static func straight(_ a: Coordinate, _ b: Coordinate, mode: TravelMode?, origin: ModeOrigin = .none, reason: String) -> LegResult {
        LegResult(mode: mode, modeOrigin: origin, status: .unchanged(reason), geometry: [a, b], cumulativeSeconds: [0, 0])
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
            out.append(TrackPoint(coordinate: c, time: Date(timeIntervalSince1970: t), kind: .inferred,
                                  routeSource: leg.source, mode: leg.mode))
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
        /// 修好的段用了哪些交通方式。
        public var repairedModes: [TravelMode: Int] = [:]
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
                if leg.status.isRepaired, let m = leg.mode { r.repairedModes[m, default: 0] += 1 }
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

    /// 需要確認的段落：低信心，以及有交通方式、應該能修卻沒修（未匹配、保留原軌跡）的段。
    public var issues: [(segment: Int, leg: Int, note: String)] {
        var list: [(Int, Int, String)] = []
        for (si, s) in segments.enumerated() {
            for (li, leg) in s.legs.enumerated() {
                switch leg.status {
                case .lowConfidence(let why): list.append((si, li, why))
                case .unchanged(let why) where !leg.isManual && leg.mode?.profile != nil:
                    list.append((si, li, "未匹配：" + why))
                default: break
                }
            }
        }
        return list
    }
}

