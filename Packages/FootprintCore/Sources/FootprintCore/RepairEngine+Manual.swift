import Foundation

/// 手動修正。原始點的時間永遠不變；補上的點時間一律在前後兩個原始時間之間、嚴格遞增。
extension RepairEngine {
    /// 把一個原始點拖到新位置（時間不變），前後兩段重新找路。
    public func moveAnchor(_ result: inout RepairResult, segment s: Int, anchor i: Int, to c: Coordinate) {
        result.segments[s].anchors[i].corrected = c
        result.segments[s].anchors[i].status = .manual
        if i > 0 { reroute(&result, segment: s, leg: i - 1) }
        if i < result.segments[s].legs.count { reroute(&result, segment: s, leg: i) }
    }

    /// 拖曳路線上的點：在這段加一個控制點（經過點），重新找路。`near` 是拖曳開始的位置，用來決定控制點的順序。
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

    /// 移動既有的控制點。
    public func moveVia(_ result: inout RepairResult, segment s: Int, leg k: Int, via v: Int, to c: Coordinate) {
        guard result.segments[s].legs[k].vias.indices.contains(v) else { return }
        result.segments[s].legs[k].vias[v] = c
        reroute(&result, segment: s, leg: k)
    }

    /// 刪除控制點。
    public func removeVia(_ result: inout RepairResult, segment s: Int, leg k: Int, via v: Int) {
        guard result.segments[s].legs[k].vias.indices.contains(v) else { return }
        result.segments[s].legs[k].vias.remove(at: v)
        reroute(&result, segment: s, leg: k)
    }

    /// 這段保留原軌跡（直線，不補點）。
    public func keepStraight(_ result: inout RepairResult, segment s: Int, leg k: Int) {
        let seg = result.segments[s]
        var leg = LegResult.straight(seg.anchors[k].corrected, seg.anchors[k + 1].corrected,
                                     mode: seg.legs[k].mode, origin: seg.legs[k].modeOrigin, reason: "手動保留原軌跡")
        leg.isManual = true
        result.segments[s].legs[k] = leg
    }

    /// 這段改成手繪：控制點之間用直線連接、不經過路網（航廈裡、沒有路網的地方用）。
    /// 補上的點時間依距離在兩個原始時間之間分配，標成手繪（manual）。
    public func drawManually(_ result: inout RepairResult, segment s: Int, leg k: Int) {
        result.segments[s].legs[k].source = .manual
        reroute(&result, segment: s, leg: k)
    }

    /// 這段回到路網找路（取消手繪）。
    public func followNetwork(_ result: inout RepairResult, segment s: Int, leg k: Int) {
        result.segments[s].legs[k].source = nil
        reroute(&result, segment: s, leg: k)
    }

    /// 改這幾段的交通方式，用新的路網重新匹配（只動這幾段；拖過的原始點保留）。
    public func setMode(_ result: inout RepairResult, segment s: Int, legs range: ClosedRange<Int>, mode: TravelMode) {
        var seg = result.segments[s]
        guard range.lowerBound >= 0, range.upperBound < seg.legs.count else { return }
        let points = seg.anchors.map(\.point)
        // 內部的點重新吸附；兩端如果另一側沒有修好的段，也重新吸附。
        for i in range.lowerBound...(range.upperBound + 1) where seg.anchors[i].status != .manual {
            let outerRepaired = (i == range.lowerBound && i > 0 && seg.legs[i - 1].status.isRepaired)
                || (i == range.upperBound + 1 && i < seg.legs.count && seg.legs[i].status.isRepaired)
            guard !outerRepaired else { continue }
            seg.anchors[i].corrected = seg.anchors[i].point.coordinate
            seg.anchors[i].status = .unchanged
        }
        var plans = seg.legs.map { LegPlan(mode: $0.mode, origin: $0.modeOrigin, problem: "不在這次範圍") }
        for k in range {
            plans[k] = plan(from: points[k], to: points[k + 1], activities: [], options: result.options, override: mode)
            seg.legs[k] = .straight(points[k].coordinate, points[k + 1].coordinate, mode: mode, origin: .user,
                                    reason: plans[k].problem ?? "")
        }
        solve(points: points, plans: plans, range: range.lowerBound..<(range.upperBound + 1),
              anchors: &seg.anchors, legs: &seg.legs, options: result.options)
        Self.finish(anchors: &seg.anchors, legs: &seg.legs)
        result.segments[s] = seg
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

    /// 手繪、找不到路時，假設的移動速度（m/s）。只影響同一段裡不同部分的時間比例，不代表實際速度。
    static func assumedSpeed(_ mode: TravelMode?) -> Double {
        switch mode?.profile {
        case .foot: return 1.3
        case .bike: return 4.4
        case .rail: return 15
        default: return 8
        }
    }

    /// 經過端點與控制點重新找路（手動修正用）。手繪的段直接用直線連接。
    public func reroute(_ result: inout RepairResult, segment s: Int, leg k: Int) {
        let seg = result.segments[s]
        var leg = seg.legs[k]
        let a = seg.anchors[k], b = seg.anchors[k + 1]
        let stops = [a.corrected] + leg.vias + [b.corrected]
        let mode = leg.mode ?? .car
        let drawn = leg.source == .manual || mode.profile == nil
        let router = drawn ? nil : mode.profile.flatMap { self.router($0) }
        router?.setClassWeights(mode.railWeights)
        let radius = mode.profile == .rail ? 200.0 : 80
        var geometry: [Coordinate] = [a.corrected]
        var seconds: [Double] = [0]
        var allRouted = true
        for (p, q) in zip(stops, stops.dropFirst()) {
            var piece: RoutePath?
            if let router, let ca = router.network.candidates(near: p, radius: radius, limit: 1, allowed: router.allowed).first,
               let cb = router.network.candidates(near: q, radius: radius, limit: 1, allowed: router.allowed).first {
                let straight = Geo.distance(p, q)
                piece = router.path(from: ca.position, to: cb.position, maxSeconds: 4 * 3600, maxMeters: 5 * straight + 3000)
            }
            let base = seconds[seconds.count - 1]
            if let piece, piece.coordinates.count >= 2 {
                var coords = piece.coordinates
                coords[0] = p; coords[coords.count - 1] = q
                geometry += coords.dropFirst()
                seconds += piece.cumulativeSeconds.dropFirst().map { base + $0 }
            } else {
                if !drawn { allRouted = false }
                geometry.append(q)
                seconds.append(base + Geo.distance(p, q) / Self.assumedSpeed(leg.mode))
            }
        }
        leg.geometry = geometry
        leg.cumulativeSeconds = seconds
        leg.isManual = true
        if drawn {
            leg.source = .manual
            leg.status = .repaired
        } else {
            leg.source = mode.profile == .rail ? .osmRail : .osmRoad
            leg.status = allRouted ? .repaired : .lowConfidence("有一部分找不到路網，用直線連接")
        }
        if (seconds.last ?? 0) <= 0 {
            leg.status = .unchanged("手動修正後沒有移動")
            leg.source = nil
        }
        result.segments[s].legs[k] = leg
    }
}
