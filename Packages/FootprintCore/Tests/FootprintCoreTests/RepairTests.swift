import XCTest
@testable import FootprintCore

final class RepairTests: XCTestCase {
    // MARK: 小路網

    /// 用公尺座標（原點 25°N 121°E）建 OSM 資料。
    func extract(nodes: [Int64: (x: Double, y: Double)], ways: [(Int64, [Int64], [String: String])]) -> OSMExtract {
        var e = OSMExtract()
        for (id, p) in nodes { e.nodes[id] = c(p.x, p.y) }
        for (id, refs, tags) in ways { e.addWay(id: id, refs: refs, tags: tags) }
        return e
    }

    func c(_ x: Double, _ y: Double) -> Coordinate {
        Coordinate(latitude: 25 + y / Geo.metersPerDegreeLatitude, longitude: 121 + x / Geo.metersPerDegreeLongitude(at: 25))
    }

    let t0 = ISOTime.parse("2026-06-24T00:00:00Z")!

    func point(_ x: Double, _ y: Double, _ seconds: Double, text: String? = nil) -> TrackPoint {
        let time = t0.addingTimeInterval(seconds)
        return TrackPoint(coordinate: c(x, y), time: time, timeText: text ?? ISOTime.format(time))
    }

    func document(_ points: [TrackPoint], mode: TravelMode?) -> FootprintDocument {
        let acts = mode.map { [Activity(start: points.first!.time, end: points.last!.time, mode: $0, probability: 0.9)] } ?? []
        return FootprintDocument(tracks: [FootprintTrack(name: "d", segments: [TrackSegment(points: points)])], activities: acts)
    }

    // MARK: 時間錨點與非平均分配

    /// 快路 1000 m 往東，接慢路 100 m 往北。轉角的時間要依兩段的預估秒數分配，而不是依距離平均。
    func testTimesFollowRoadSpeedBetweenAnchors() throws {
        let e = extract(nodes: [1: (0, 0), 2: (1000, 0), 3: (1000, 100)],
                        ways: [(10, [1, 2], ["highway": "primary", "maxspeed": "100"]),
                               (11, [2, 3], ["highway": "residential"])])
        let engine = RepairEngine(extract: e, signalDelay: 0)
        let a = point(0, 0, 0, text: "2026-06-24T09:00:00.000+09:00")
        let b = point(1000, 100, 120, text: "2026-06-24T09:02:00.000+09:00")
        let result = engine.repair(document([a, b], mode: .car))
        let out = result.output().allPoints
        // 原始點：時間字串一字不差
        XCTAssertEqual(out.filter { $0.kind == .original }.map(\.timeText), [a.timeText, b.timeText])
        let corner = try XCTUnwrap(out.first { $0.kind == .inferred && Geo.distance($0.coordinate, c(1000, 0)) < 1 })
        // 預估秒數：1000 m ÷ 80 km/h（速限 ×0.85，上限主要道路 50×1.6）= 45 s，100 m ÷ 24 km/h = 15 s → 轉角在 120 × 45 / 60 = 90 s
        let t = corner.time.timeIntervalSince(t0)
        XCTAssertEqual(t, 90, accuracy: 1)
        // 平均分配會是 120 × 1000 / 1100 ≈ 109 s
        XCTAssertGreaterThan(abs(t - 109), 15)
        // 時間嚴格遞增
        XCTAssertTrue(zip(out, out.dropFirst()).allSatisfy { $0.time < $1.time })
    }

    func testFixedSpacingAddsPointsAndKeepsOrder() {
        let e = extract(nodes: [1: (0, 0), 2: (1000, 0)], ways: [(10, [1, 2], ["highway": "residential"])])
        let engine = RepairEngine(extract: e)
        var options = RepairOptions()
        options.spacing = .every(100)
        let result = engine.repair(document([point(0, 0, 0), point(1000, 0, 300)], mode: .car), options: options)
        let out = result.output().allPoints
        XCTAssertEqual(out.filter { $0.kind == .inferred }.count, 9)
        XCTAssertTrue(zip(out, out.dropFirst()).allSatisfy { $0.time < $1.time })
        // 補上的點時間是整數秒
        XCTAssertTrue(out.filter { $0.kind == .inferred }.allSatisfy { $0.time.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) == 0 })
    }

    // MARK: 偏移修正與找路

    /// 兩條平行的路：點偏在中間但靠近北邊那條，而且兩點間只有北邊那條連得到。
    func testSnapsOffsetPointsAndRebuildsTurns() throws {
        // L 形道路：往東 600 m 再往北 600 m；觀測點只有起點、轉角附近缺漏、終點，且有 15 m 偏移。
        let e = extract(nodes: [1: (0, 0), 2: (300, 0), 3: (600, 0), 4: (600, 300), 5: (600, 600)],
                        ways: [(10, [1, 2, 3], ["highway": "tertiary"]), (11, [3, 4, 5], ["highway": "tertiary"])])
        let engine = RepairEngine(extract: e)
        let pts = [point(0, 15, 0), point(300, -12, 30), point(585, 300, 90), point(612, 600, 120)]
        let result = engine.repair(document(pts, mode: .car))
        let seg = result.segments[0]
        XCTAssertEqual(seg.anchors.map(\.status), [.snapped, .snapped, .snapped, .snapped])
        XCTAssertEqual(seg.anchors[0].offset, 15, accuracy: 0.5)
        XCTAssertTrue(seg.legs.allSatisfy { $0.status == .repaired })
        // 第二段要經過轉角
        XCTAssertTrue(seg.legs[1].geometry.contains { Geo.distance($0, c(600, 0)) < 1 })
        let report = result.report
        XCTAssertEqual(report.repairedLegs, 3)
        XCTAssertEqual(report.snapped, 4)
    }

    func testOneWayIsRespected() {
        // 方形街廓，北邊那條是往西單行道。從 A(0,0) 到 B(0,200)…直接往北那條被禁止（往南單行），要繞東邊。
        let e = extract(nodes: [1: (0, 0), 2: (0, 200), 3: (200, 200), 4: (200, 0)],
                        ways: [(10, [2, 1], ["highway": "residential", "oneway": "yes"]),
                               (11, [1, 4, 3, 2], ["highway": "residential"])])
        let engine = RepairEngine(extract: e)
        let result = engine.repair(document([point(0, 5, 0), point(0, 195, 180)], mode: .car))
        let leg = result.segments[0].legs[0]
        XCTAssertTrue(leg.status.isRepaired)
        XCTAssertTrue(leg.geometry.contains { Geo.distance($0, c(200, 200)) < 1 }, "應該繞東邊")
        // 步行可以逆向
        let walk = engine.repair(document([point(0, 5, 0), point(0, 195, 180)], mode: .walking))
        XCTAssertFalse(walk.segments[0].legs[0].geometry.contains { Geo.distance($0, c(200, 200)) < 1 })
    }

    // MARK: 不修的情況

    func testNonRoadModesAndGapsStayRaw() {
        let e = extract(nodes: [1: (0, 0), 2: (5000, 0)], ways: [(10, [1, 2], ["highway": "primary"])])
        let engine = RepairEngine(extract: e)
        let flight = engine.repair(document([point(0, 0, 0), point(5000, 0, 600)], mode: .flying))
        XCTAssertFalse(flight.segments[0].legs[0].status.isRepaired)
        XCTAssertTrue(flight.segments[0].legs[0].status.note?.contains("飛機") ?? false)
        XCTAssertEqual(flight.output().allPoints.count, 2)

        // 依速度猜的交通方式：超過 30 分鐘不補
        var guess = RepairOptions()
        guess.fallback = .automatic
        let gap = engine.repair(document([point(0, 0, 0), point(5000, 0, 4000)], mode: nil), options: guess)
        XCTAssertTrue(gap.segments[0].legs[0].status.note?.contains("間隔太久") ?? false)
        // 有活動資料：允許到 6 小時，再長就不補
        let long = engine.repair(document([point(0, 0, 0), point(5000, 0, 7 * 3600)], mode: .car))
        XCTAssertTrue(long.segments[0].legs[0].status.note?.contains("間隔太久") ?? false)

        // 有活動資料，但這段時間不在任何移動裡（停留）
        var doc = document([point(0, 0, 0), point(5000, 0, 600)], mode: nil)
        doc.activities = [Activity(start: t0.addingTimeInterval(1000), end: t0.addingTimeInterval(2000), mode: .car)]
        XCTAssertFalse(engine.repair(doc).segments[0].legs[0].status.isRepaired)
    }

    func testOutlierIsRelocatedAndFlagged() {
        let e = extract(nodes: [1: (0, 0), 2: (2000, 0)], ways: [(10, [1, 2], ["highway": "secondary"])])
        let engine = RepairEngine(extract: e)
        let pts = [point(0, 0, 0), point(500, 3, 40), point(1000, 250, 80), point(1500, -4, 120), point(2000, 0, 160)]
        let result = engine.repair(document(pts, mode: .car))
        let seg = result.segments[0]
        XCTAssertEqual(seg.anchors[2].status, .relocated)
        XCTAssertLessThan(abs(seg.anchors[2].corrected.latitude - 25), 1e-6) // 放回路上
        XCTAssertEqual(seg.anchors[2].point.timeText, pts[2].timeText)
        if case .lowConfidence = seg.legs[1].status {} else { XCTFail("離群點相鄰的段要標低信心") }
        XCTAssertFalse(result.issues.isEmpty)
    }

    // MARK: 手動修正

    func testManualAnchorMoveAndViaKeepTimes() throws {
        // 兩條路連接 A、B：南邊短路、北邊繞路。自動會走南邊；手動拖一個經過點到北邊。
        let e = extract(nodes: [1: (0, 0), 2: (500, 0), 3: (0, 200), 4: (500, 200)],
                        ways: [(10, [1, 2], ["highway": "residential"]),
                               (11, [1, 3, 4, 2], ["highway": "residential"])])
        let engine = RepairEngine(extract: e)
        let pts = [point(0, 0, 0), point(500, 0, 120)]
        var result = engine.repair(document(pts, mode: .car))
        XCTAssertFalse(result.segments[0].legs[0].geometry.contains { Geo.distance($0, c(250, 200)) < 30 })

        engine.addVia(&result, segment: 0, leg: 0, near: c(250, 0), to: c(250, 200))
        let leg = result.segments[0].legs[0]
        XCTAssertTrue(leg.isManual)
        XCTAssertTrue(leg.geometry.contains { Geo.distance($0, c(0, 200)) < 1 })
        let out = result.output().allPoints
        XCTAssertEqual(out.filter { $0.kind == .original }.map(\.timeText), pts.map(\.timeText))
        XCTAssertTrue(zip(out, out.dropFirst()).allSatisfy { $0.time < $1.time })

        engine.moveAnchor(&result, segment: 0, anchor: 1, to: c(500, 10))
        XCTAssertEqual(result.segments[0].anchors[1].status, .manual)
        XCTAssertEqual(result.output().allPoints.last?.timeText, pts[1].timeText)

        engine.keepStraight(&result, segment: 0, leg: 0)
        XCTAssertEqual(result.output().allPoints.count, 2)
        engine.resetSegment(&result, segment: 0)
        XCTAssertEqual(result.segments[0].legs, result.segments[0].automaticLegs)
        XCTAssertEqual(result.segments[0].anchors, result.segments[0].automaticAnchors)
    }

    /// 匯出後再匯入、再修一次：只用原始點，位置回到原本的，時間不變。
    func testRepairingExportedFileIsStable() throws {
        let e = extract(nodes: [1: (0, 0), 2: (600, 0), 3: (600, 600)],
                        ways: [(10, [1, 2, 3], ["highway": "tertiary"])])
        let engine = RepairEngine(extract: e)
        let pts = [point(0, 10, 0), point(610, 590, 120)]
        let first = engine.repair(document(pts, mode: .car))
        var reread = try GPX.read(GPX.write(first.output())).document
        reread.activities = document(pts, mode: .car).activities
        XCTAssertGreaterThan(reread.pointCount, 2)
        let second = engine.repair(reread)
        XCTAssertEqual(second.segments[0].anchors.count, 2)
        XCTAssertEqual(second.segments[0].anchors[0].point.coordinate.latitude, pts[0].coordinate.latitude, accuracy: 1e-7)
        XCTAssertEqual(second.output().allPoints.map(\.timeText), first.output().allPoints.map(\.timeText))
    }

    // MARK: 真實路網

    /// 那霸國際通附近的真實 OSM 資料，走路約 840 m、5 個帶 8 m 雜訊的點。
    func testRealStreetsWalking() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/naha-kokusai.osm.pbf", withExtension: nil))
        let engine = RepairEngine(extract: try OSMPBF.read(url: url, bounds: nil), profiles: [.foot])
        let truth: [(Double, Double)] = [
            (26.214727, 127.684470), (26.214776, 127.684389), (26.214658, 127.684124), (26.214567, 127.683986),
            (26.214624, 127.683927), (26.214754, 127.683885), (26.214813, 127.683970), (26.214925, 127.684296),
            (26.214968, 127.684514), (26.215026, 127.684594), (26.215109, 127.684813), (26.215181, 127.685012),
            (26.215245, 127.685273), (26.215282, 127.685341), (26.215460, 127.685862), (26.215514, 127.686031),
            (26.215655, 127.686481), (26.215905, 127.687280), (26.216123, 127.687947), (26.216250, 127.688361),
            (26.216432, 127.688866), (26.216488, 127.689080), (26.216585, 127.689371), (26.216676, 127.689658),
            (26.216792, 127.689961), (26.216822, 127.690055), (26.216561, 127.690136), (26.216256, 127.690241),
            (26.216322, 127.690493),
        ]
        let truthLine = truth.map { Coordinate(latitude: $0.0, longitude: $0.1) }
        let obs: [(Double, Double)] = [(26.214817, 127.684478), (26.215241, 127.684905), (26.215787, 127.686942),
                                       (26.216470, 127.689094), (26.216374, 127.690490)]
        let points = obs.enumerated().map { i, o in
            TrackPoint(coordinate: Coordinate(latitude: o.0, longitude: o.1), time: t0.addingTimeInterval(Double(i) * 150))
        }
        let result = engine.repair(document(points, mode: .walking))
        XCTAssertEqual(result.report.repairedLegs, 4)
        let out = result.output().allPoints
        let near = out.filter { Geo.distance($0.coordinate, toPolyline: truthLine) < 15 }.count
        XCTAssertGreaterThanOrEqual(Double(near) / Double(out.count), 0.9)
        XCTAssertEqual(out.filter { $0.kind == .original }.map(\.timeText), points.map(\.timeText))
    }

    // MARK: 路網規則

    func testRoadRules() {
        XCTAssertNil(RoadRule(tags: ["highway": "footway"], profile: .car))
        XCTAssertNil(RoadRule(tags: ["highway": "motorway"], profile: .foot))
        XCTAssertNil(RoadRule(tags: ["highway": "residential", "access": "no"], profile: .car))
        XCTAssertNotNil(RoadRule(tags: ["highway": "residential", "access": "private"], profile: .car))
        XCTAssertEqual(RoadRule(tags: ["highway": "motorway"], profile: .car)?.backward, false)
        XCTAssertEqual(RoadRule(tags: ["highway": "primary", "oneway": "-1"], profile: .car)?.forward, false)
        XCTAssertEqual(RoadRule(tags: ["highway": "primary", "oneway": "yes"], profile: .foot)?.backward, true)
        XCTAssertNil(RoadRule(tags: ["highway": "footway"], profile: .bike))
        XCTAssertNotNil(RoadRule(tags: ["highway": "footway", "bicycle": "yes"], profile: .bike))
        XCTAssertEqual(RoadRule.maxspeed("50 mph") ?? 0, 80.45, accuracy: 0.01)
        XCTAssertNil(RoadRule.maxspeed("JP:urban"))
        let fast = RoadRule(tags: ["highway": "primary", "maxspeed": "100"], profile: .car)!
        XCTAssertEqual(fast.speed * 3.6, 80, accuracy: 0.01)
    }

    func testSimplifyKeepsCorners() {
        let line = [c(0, 0), c(100, 0.2), c(200, 0), c(200, 100)]
        XCTAssertEqual(Geo.simplifyIndices(line, tolerance: 1), [0, 2, 3])
    }
}
