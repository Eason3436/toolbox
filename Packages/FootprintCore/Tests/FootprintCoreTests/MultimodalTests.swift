import XCTest
@testable import FootprintCore

/// 第二階段：多交通方式、軌道、航廈／室內、長距離缺點、手繪控制點。
/// 全部用程式產生的假座標（原點 25°N 121°E 的公尺座標），不含任何真實行程。
final class MultimodalTests: XCTestCase {
    let t0 = ISOTime.parse("2026-06-24T00:00:00Z")!

    func c(_ x: Double, _ y: Double) -> Coordinate {
        Coordinate(latitude: 25 + y / Geo.metersPerDegreeLatitude, longitude: 121 + x / Geo.metersPerDegreeLongitude(at: 25))
    }

    func point(_ x: Double, _ y: Double, _ seconds: Double, text: String? = nil) -> TrackPoint {
        let time = t0.addingTimeInterval(seconds)
        return TrackPoint(coordinate: c(x, y), time: time, timeText: text ?? ISOTime.format(time))
    }

    /// 節點 id → 公尺座標；路：(id, 節點, 標籤)。
    func extract(_ nodes: [Int64: (Double, Double)], _ ways: [(Int64, [Int64], [String: String])]) -> OSMExtract {
        var e = OSMExtract()
        for (id, p) in nodes { e.nodes[id] = c(p.0, p.1) }
        for (id, refs, tags) in ways { e.addWay(id: id, refs: refs, tags: tags) }
        return e
    }

    func doc(_ points: [TrackPoint], _ activities: [(Double, Double, TravelMode)] = []) -> FootprintDocument {
        FootprintDocument(tracks: [FootprintTrack(name: "d", segments: [TrackSegment(points: points)])],
                          activities: activities.map { Activity(start: t0.addingTimeInterval($0.0), end: t0.addingTimeInterval($0.1), mode: $0.2, probability: 0.9) })
    }

    func assertTimesValid(_ out: [TrackPoint], originals: [TrackPoint], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(out.filter { $0.kind == .original }.map(\.timeText), originals.map(\.timeText), "原始時間字串不能變", file: file, line: line)
        XCTAssertTrue(zip(out, out.dropFirst()).allSatisfy { $0.time < $1.time }, "時間要嚴格遞增", file: file, line: line)
    }

    // MARK: 長距離只剩兩點

    /// 時間軸常見：40 分鐘的車程只有頭尾兩點。沿著路網補點，時間依各路段預估秒數分配（高速公路快、市區慢），不是平均。
    func testLongGapWithTwoPointsFollowsRoadSpeeds() throws {
        let e = extract([1: (0, 0), 2: (2000, 0), 3: (2000, 20000), 4: (4000, 20000)],
                        [(10, [1, 2], ["highway": "residential"]),
                         (11, [2, 3], ["highway": "motorway", "oneway": "no"]),
                         (12, [3, 4], ["highway": "residential"])])
        let engine = RepairEngine(extract: e, signalDelay: 0)
        let a = point(0, 5, 0, text: "2026-06-24T08:00:00+08:00"), b = point(4000, 19995, 2400, text: "2026-06-24T08:40:00+08:00")
        let result = engine.repair(doc([a, b], [(0, 2400, .car)]))
        let leg = result.segments[0].legs[0]
        XCTAssertEqual(leg.status, .repaired)
        XCTAssertEqual(leg.source, .osmRoad)
        let out = result.output().allPoints
        assertTimesValid(out, originals: [a, b])
        // 預估：2 km ÷ 24 km/h = 300 s、20 km ÷ 90 km/h = 800 s、2 km ÷ 24 km/h = 300 s → 第一個轉折在 2400 × 300 / 1400 ≈ 514 s
        let first = try XCTUnwrap(out.first { $0.kind == .inferred && Geo.distance($0.coordinate, c(2000, 0)) < 1 })
        XCTAssertEqual(first.time.timeIntervalSince(t0), 514, accuracy: 2)
        // 依距離平均會是 2400 × 2 / 24 = 200 s
        XCTAssertGreaterThan(abs(first.time.timeIntervalSince(t0) - 200), 100)
        XCTAssertTrue(out.filter { $0.kind == .inferred }.allSatisfy { $0.routeSource == .osmRoad && $0.mode == .car })
    }

    /// 長距離的路網走廊要比 1.5 km 寬（山路、海岸線會偏離直線很多）。
    func testCoverageCorridorWidensForLongLegs() {
        let d = doc([point(0, 0, 0), point(50_000, 0, 3000)], [(0, 3000, .car)])
        let tiles = CoverageTiles(document: d, size: 0.01, margin: 1500)
        XCTAssertTrue(tiles.contains(latitude: c(25_000, 6000).latitude, longitude: c(25_000, 6000).longitude))
        XCTAssertFalse(tiles.contains(latitude: c(25_000, 20_000).latitude, longitude: c(25_000, 20_000).longitude))
    }

    // MARK: 軌道

    /// 捷運線旁邊有平行的大馬路和高鐵：搭捷運的點偏到馬路上，也只能吸附到捷運軌道。
    func testSubwayMatchesSubwayNotParallelRoadOrHighSpeedRail() throws {
        let e = extract([1: (0, 0), 2: (1500, 0), 3: (3000, 0),
                         11: (0, 45), 12: (3000, 45),
                         21: (0, -90), 22: (3000, -90)],
                        [(1, [1, 2, 3], ["railway": "subway"]),
                         (2, [11, 12], ["highway": "primary"]),
                         (3, [21, 22], ["railway": "rail", "highspeed": "yes"])])
        let engine = RepairEngine(extract: e)
        let pts = [point(0, 40, 0), point(1500, -60, 150), point(3000, 42, 300)]
        let result = engine.repair(doc(pts, [(0, 300, .subway)]))
        let seg = result.segments[0]
        XCTAssertTrue(seg.legs.allSatisfy { $0.status.isRepaired && $0.source == .osmRail })
        for a in seg.anchors { XCTAssertLessThan(Geo.distance(a.corrected, toPolyline: [c(0, 0), c(3000, 0)]), 1) }
        let out = result.output().allPoints
        assertTimesValid(out, originals: pts)
        XCTAssertTrue(out.filter { $0.kind == .inferred }.allSatisfy { $0.mode == .subway && $0.routeSource == .osmRail })
    }

    /// 單軌只走單軌；附近只有一般鐵路時保留原軌跡、標示未匹配，不吸到鐵路或道路上。
    func testMonorailOnlyUsesMonorail() {
        let monorail = extract([1: (0, 0), 2: (2000, 0), 11: (0, 30), 12: (2000, 30)],
                               [(1, [1, 2], ["railway": "monorail"]), (2, [11, 12], ["railway": "rail"])])
        let pts = [point(0, 25, 0), point(2000, 25, 240)]
        let ok = RepairEngine(extract: monorail).repair(doc(pts, [(0, 240, .monorail)]))
        XCTAssertEqual(ok.segments[0].legs[0].status, .repaired)
        XCTAssertLessThan(Geo.distance(ok.segments[0].anchors[0].corrected, c(0, 0)), 1)

        let railOnly = extract([11: (0, 30), 12: (2000, 30), 21: (0, 60), 22: (2000, 60)],
                               [(2, [11, 12], ["railway": "rail"]), (3, [21, 22], ["highway": "primary"])])
        let none = RepairEngine(extract: railOnly).repair(doc(pts, [(0, 240, .monorail)]))
        let leg = none.segments[0].legs[0]
        XCTAssertFalse(leg.status.isRepaired)
        XCTAssertTrue(leg.status.note?.contains("單軌軌道") ?? false, leg.status.note ?? "")
        XCTAssertEqual(none.segments[0].anchors.map(\.status), [.unchanged, .unchanged])
        XCTAssertEqual(none.output().allPoints.map(\.coordinate), pts.map(\.coordinate))
        XCTAssertFalse(none.issues.isEmpty, "未匹配的段要列在需要確認")
    }

    /// 搭火車但附近只有道路：不能硬吸到汽車道路。
    func testTrainNeverSnapsToRoads() {
        let e = extract([1: (0, 0), 2: (8000, 0)], [(1, [1, 2], ["highway": "trunk"])])
        let pts = [point(0, 20, 0), point(4000, 20, 120), point(8000, 20, 240)]
        let result = RepairEngine(extract: e).repair(doc(pts, [(0, 240, .train)]))
        XCTAssertTrue(result.segments[0].legs.allSatisfy { !$0.status.isRepaired })
        XCTAssertTrue(result.segments[0].anchors.allSatisfy { $0.status == .unchanged })
        XCTAssertEqual(result.output().allPoints.count, 3)
    }

    /// 高鐵 280 km/h：當成一般火車（上限 180 km/h）會被判定速度不合理；高鐵可以。
    func testHighSpeedRailSpeedLimits() {
        let e = extract([1: (0, 0), 2: (70_000, 0)], [(1, [1, 2], ["railway": "rail", "highspeed": "yes", "maxspeed": "300"])])
        let engine = RepairEngine(extract: e)
        let pts = [point(0, 10, 0), point(70_000, 10, 900)]
        XCTAssertEqual(engine.repair(doc(pts, [(0, 900, .highSpeedRail)])).segments[0].legs[0].status, .repaired)
        let train = engine.repair(doc(pts, [(0, 900, .train)])).segments[0].legs[0]
        XCTAssertTrue(train.status.note?.contains("速度不合理") ?? false, train.status.note ?? "")
    }

    /// 沒有活動資料：兩端都在軌道旁、附近沒有道路、速度像火車 → 推測為火車，標成「依速度推測」。
    func testAutomaticModeDetectsTrain() {
        let e = extract([1: (0, 0), 2: (6000, 0), 11: (0, 800), 12: (6000, 800)],
                        [(1, [1, 2], ["railway": "rail"]), (2, [11, 12], ["highway": "primary"])])
        let result = RepairEngine(extract: e).repair(doc([point(0, 30, 0), point(6000, 30, 300)]))
        let leg = result.segments[0].legs[0]
        XCTAssertEqual(leg.mode, .train)
        XCTAssertEqual(leg.modeOrigin, .inferred)
        XCTAssertEqual(leg.source, .osmRail)
    }

    // MARK: 混合轉乘

    /// 步行到車站 → 捷運 → 步行出站。每段用自己的路網，轉乘點時間不變。
    func testMixedTransferWalkSubwayWalk() {
        let e = extract([1: (0, 100), 2: (0, 0), 3: (0, -60),
                         11: (0, 0), 12: (3000, 0),
                         21: (3000, 0), 22: (3000, 300)],
                        [(1, [1, 2, 3], ["highway": "footway"]),
                         (2, [11, 12], ["railway": "subway", "tunnel": "yes"]),
                         (3, [21, 22], ["highway": "residential"])])
        let engine = RepairEngine(extract: e)
        let pts = [point(5, 100, 0), point(5, 5, 90), point(1500, 10, 240), point(2995, 5, 390), point(3005, 290, 600)]
        let result = engine.repair(doc(pts, [(0, 90, .walking), (90, 390, .subway), (390, 600, .walking)]))
        let legs = result.segments[0].legs
        XCTAssertEqual(legs.map(\.mode), [.walking, .subway, .subway, .walking])
        XCTAssertEqual(legs.map(\.source), [.osmRoad, .osmRail, .osmRail, .osmRoad])
        XCTAssertTrue(legs.allSatisfy { $0.status.isRepaired })
        assertTimesValid(result.output().allPoints, originals: pts)
    }

    // MARK: 航廈、室內

    /// 航廈裡走路，旁邊 20 m 就是航廈前的車道：有航廈範圍時，裡面的點不會被吸到車道上。
    func testWalkingInsideTerminalIsNotSnappedToAdjacentRoad() {
        var e = extract([1: (-200, 0), 2: (600, 0),
                         101: (0, 5), 102: (400, 5), 103: (400, 205), 104: (0, 205)],
                        [(1, [1, 2], ["highway": "service"])])
        e.addWay(id: 100, refs: [101, 102, 103, 104, 101], tags: ["aeroway": "terminal", "building": "yes"])
        let engine = RepairEngine(extract: e)
        XCTAssertEqual(engine.areas.count, 1)
        let pts = [point(50, 25, 0), point(150, 22, 90), point(250, 28, 180), point(350, 24, 270)]
        let result = engine.repair(doc(pts, [(0, 270, .walking)]))
        let seg = result.segments[0]
        XCTAssertTrue(seg.anchors.allSatisfy { $0.status == .unchanged && $0.area == .terminal })
        XCTAssertTrue(seg.legs.allSatisfy { !$0.status.isRepaired })
        XCTAssertTrue(seg.legs[0].status.note?.contains("航廈") ?? false, seg.legs[0].status.note ?? "")
        XCTAssertEqual(result.output().allPoints.map(\.coordinate), pts.map(\.coordinate))
        // 汽車在航廈前的車道照樣可以吸附
        let car = engine.repair(doc(pts, [(0, 270, .car)]))
        XCTAssertTrue(car.segments[0].legs.allSatisfy { $0.status.isRepaired })
    }

    /// 航廈裡有畫室內通道時，步行可以吸附到通道（而不是外面的車道）。
    func testWalkingInsideTerminalUsesIndoorCorridor() {
        var e = extract([1: (-200, 0), 2: (600, 0), 5: (20, 30), 6: (380, 30),
                         101: (0, 5), 102: (400, 5), 103: (400, 205), 104: (0, 205)],
                        [(1, [1, 2], ["highway": "service"]), (2, [5, 6], ["highway": "corridor"])])
        e.addWay(id: 100, refs: [101, 102, 103, 104, 101], tags: ["aeroway": "terminal"])
        let engine = RepairEngine(extract: e)
        let pts = [point(50, 22, 0), point(200, 18, 120), point(350, 24, 240)]
        let seg = engine.repair(doc(pts, [(0, 240, .walking)])).segments[0]
        XCTAssertTrue(seg.legs.allSatisfy { $0.status.isRepaired })
        for a in seg.anchors { XCTAssertLessThan(Geo.distance(a.corrected, toPolyline: [c(20, 30), c(380, 30)]), 1) }
    }

    /// 沒有航廈資料時：步行中間幾個點離路網太遠（室內），以合理速度走得到 → 是真的在路網外，
    /// 保留原軌跡，不會被當成離群點放回馬路上。
    func testIndoorWalkWithoutAreaDataIsKeptRaw() {
        let e = extract([1: (0, 0), 2: (600, 0)], [(1, [1, 2], ["highway": "residential"])])
        let pts = [point(0, 3, 0), point(150, 120, 120), point(300, 130, 240), point(450, 110, 360), point(600, 2, 480)]
        let result = RepairEngine(extract: e).repair(doc(pts, [(0, 480, .walking)]))
        let seg = result.segments[0]
        XCTAssertFalse(seg.anchors.contains { $0.status == .relocated })
        XCTAssertTrue(seg.legs.allSatisfy { !$0.status.isRepaired })
        XCTAssertEqual(result.output().allPoints.map(\.coordinate), pts.map(\.coordinate), "頭尾單獨吸附也要放回原位")
    }

    /// 開車時離開道路的點是定位誤差：照舊放回推估路線上並標低信心。
    func testCarOutlierStillRelocated() {
        let e = extract([1: (0, 0), 2: (2000, 0)], [(1, [1, 2], ["highway": "secondary"])])
        let pts = [point(0, 0, 0), point(500, 3, 40), point(1000, 250, 80), point(1500, -4, 120), point(2000, 0, 160)]
        let seg = RepairEngine(extract: e).repair(doc(pts, [(0, 160, .car)])).segments[0]
        XCTAssertEqual(seg.anchors[2].status, .relocated)
    }

    func testAreaIndexKinds() {
        var areas = AreaIndex()
        areas.add(kind: .airport, ring: [c(0, 0), c(1000, 0), c(1000, 1000), c(0, 1000)])
        areas.add(kind: .terminal, ring: [c(100, 100), c(300, 100), c(300, 200), c(100, 200)])
        XCTAssertEqual(areas.kind(at: c(200, 150)), .terminal)
        XCTAssertEqual(areas.kind(at: c(800, 800)), .airport)
        XCTAssertNil(areas.kind(at: c(1200, 500)))
        XCTAssertEqual(OSMArea.kind(tags: ["railway": "station", "building": "yes"]), .station)
        XCTAssertEqual(OSMArea.kind(tags: ["highway": "pedestrian", "area": "yes"]), .plaza)
        XCTAssertNil(OSMArea.kind(tags: ["building": "yes"]))
    }

    // MARK: 航空、船舶、沒有路網、資料不足

    func testFlightAndFerryNeverSnap() {
        let e = extract([1: (0, 0), 2: (20_000, 0)], [(1, [1, 2], ["highway": "primary"]), (2, [1, 2], ["railway": "rail"])])
        let engine = RepairEngine(extract: e)
        let pts = [point(0, 10, 0), point(10_000, 10, 600), point(20_000, 10, 1200)]
        for mode in [TravelMode.flying, .ferry] {
            let r = engine.repair(doc(pts, [(0, 1200, mode)]))
            XCTAssertTrue(r.segments[0].legs.allSatisfy { !$0.status.isRepaired && $0.status.note?.contains(mode.label) == true })
            XCTAssertTrue(r.segments[0].anchors.allSatisfy { $0.status == .unchanged })
            XCTAssertEqual(r.output().allPoints.map(\.coordinate), pts.map(\.coordinate))
            XCTAssertTrue(r.issues.isEmpty, "飛機、船本來就不修，不算問題")
        }
    }

    /// 沒有網路、沒有路網檔（空的路網）：全部保留原樣並說明原因。
    func testNoNetworkKeepsEverything() {
        let engine = RepairEngine(extract: OSMExtract())
        XCTAssertEqual(engine.edgeCount, 0)
        let pts = [point(0, 0, 0), point(500, 0, 60)]
        let r = engine.repair(doc(pts, [(0, 60, .car)]))
        XCTAssertTrue(r.segments[0].legs[0].status.note?.contains("沒有汽機車路網") ?? false)
        XCTAssertEqual(r.output().allPoints.map(\.timeText), pts.map(\.timeText))
    }

    func testInsufficientData() {
        let e = extract([1: (0, 0), 2: (500, 0)], [(1, [1, 2], ["highway": "residential"])])
        let engine = RepairEngine(extract: e)
        let single = engine.repair(doc([point(0, 5, 0)], [(0, 60, .car)]))
        XCTAssertEqual(single.segments[0].legs.count, 0)
        XCTAssertEqual(single.output().allPoints.count, 1)
        let same = engine.repair(doc([point(0, 5, 0), point(500, 5, 0)], [(0, 60, .car)]))
        XCTAssertTrue(same.segments[0].legs[0].status.note?.contains("時間重複") ?? false)
    }

    // MARK: 手動指定交通方式、手繪控制點

    /// 時間軸把捷運誤判成開車：使用者把那幾段改成捷運，只有那幾段重新匹配。
    func testSetModeRematchesOnlyThatRange() {
        let e = extract([1: (0, 0), 2: (3000, 0), 11: (0, 60), 12: (3000, 60), 22: (3000, 600)],
                        [(1, [1, 2], ["railway": "subway"]), (2, [11, 12], ["highway": "primary"]), (3, [12, 22], ["highway": "residential"])])
        let engine = RepairEngine(extract: e)
        let pts = [point(0, 30, 0), point(1500, 30, 150), point(3000, 30, 300), point(3000, 590, 400)]
        var result = engine.repair(doc(pts, [(0, 400, .car)]))
        XCTAssertEqual(result.segments[0].legs[0].source, .osmRoad)
        let lastLeg = result.segments[0].legs[2]
        XCTAssertEqual(lastLeg.status, .repaired)
        engine.setMode(&result, segment: 0, legs: 0...1, mode: .subway)
        let legs = result.segments[0].legs
        XCTAssertEqual(legs[0].mode, .subway)
        XCTAssertEqual(legs[0].modeOrigin, .user)
        XCTAssertEqual(legs[0].source, .osmRail)
        XCTAssertLessThan(Geo.distance(result.segments[0].anchors[1].corrected, c(1500, 0)), 1)
        XCTAssertEqual(legs[2], lastLeg, "範圍外的段不動")
        assertTimesValid(result.output().allPoints, originals: pts)
    }

    /// 航廈裡沒有路網：使用者手繪路線、加控制點、拖曳、刪除。補點時間在兩個原始時間之間、遞增，標成手繪。
    func testDrawManuallyWithControlPoints() throws {
        let e = extract([1: (-500, -300), 2: (500, -300)], [(1, [1, 2], ["highway": "service"])])
        let engine = RepairEngine(extract: e)
        let pts = [point(0, 0, 0), point(300, 0, 300)]
        var result = engine.repair(doc(pts, [(0, 300, .walking)]))
        XCTAssertFalse(result.segments[0].legs[0].status.isRepaired)

        engine.drawManually(&result, segment: 0, leg: 0)
        engine.addVia(&result, segment: 0, leg: 0, near: c(150, 0), to: c(150, 100))
        var leg = result.segments[0].legs[0]
        XCTAssertEqual(leg.source, .manual)
        XCTAssertEqual(leg.geometry.count, 3, "手繪：控制點之間直線，不經過路網")
        var out = result.output().allPoints
        assertTimesValid(out, originals: pts)
        let via = try XCTUnwrap(out.first { $0.kind == .inferred })
        XCTAssertEqual(via.routeSource, .manual)
        // 兩邊等長 → 控制點在中間時間
        XCTAssertEqual(via.time.timeIntervalSince(t0), 150, accuracy: 1)

        engine.addVia(&result, segment: 0, leg: 0, near: c(220, 50), to: c(250, 60))
        XCTAssertEqual(result.segments[0].legs[0].vias.count, 2)
        engine.moveVia(&result, segment: 0, leg: 0, via: 0, to: c(100, 150))
        XCTAssertEqual(result.segments[0].legs[0].vias[0], c(100, 150))
        engine.removeVia(&result, segment: 0, leg: 0, via: 1)
        leg = result.segments[0].legs[0]
        XCTAssertEqual(leg.vias, [c(100, 150)])
        out = result.output().allPoints
        assertTimesValid(out, originals: pts)
        XCTAssertTrue(out.allSatisfy { $0.time >= pts[0].time && $0.time <= pts[1].time })

        // 改回路網找路
        engine.followNetwork(&result, segment: 0, leg: 0)
        XCTAssertNotEqual(result.segments[0].legs[0].source, .manual)
    }

    // MARK: GPX 往返

    /// 匯出 → 再讀回來：路線來源與交通方式標記保留，原始點時間字串不變；關掉標記時是乾淨的標準 GPX。
    func testGPXRoundTripKeepsSourceAndMode() throws {
        let e = extract([1: (0, 0), 2: (3000, 0)], [(1, [1, 2], ["railway": "subway"])])
        let pts = [point(0, 20, 0, text: "2026-06-24T08:00:00.000+08:00"), point(3000, 20, 300, text: "2026-06-24T08:05:00.000+08:00")]
        var options = RepairOptions()
        options.spacing = .every(500)
        let result = RepairEngine(extract: e).repair(doc(pts, [(0, 300, .subway)]), options: options)
        let data = GPX.write(result.output())
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("<repair:source>osm-rail</repair:source>"))
        XCTAssertTrue(text.contains("<repair:mode>subway</repair:mode>"))
        let back = try GPX.read(data).document.allPoints
        XCTAssertEqual(back.filter { $0.kind == .original }.map(\.timeText), pts.map(\.timeText))
        XCTAssertTrue(back.filter { $0.kind == .inferred }.allSatisfy { $0.routeSource == .osmRail && $0.mode == .subway })
        XCTAssertGreaterThan(back.filter { $0.kind == .inferred }.count, 3)

        let plain = String(decoding: GPX.write(result.output(), options: GPX.WriteOptions(includeRepairTags: false)), as: UTF8.self)
        XCTAssertFalse(plain.contains("repair:"))
        XCTAssertTrue(plain.contains("<time>2026-06-24T08:00:00.000+08:00</time>"))
    }

    // MARK: OSM 讀取

    func testOSMXMLReadsRailAndAreas() throws {
        let xml = """
        <?xml version="1.0"?><osm version="0.6">
        <node id="1" lat="25.0" lon="121.0"/><node id="2" lat="25.0" lon="121.01"/>
        <node id="3" lat="25.001" lon="121.0"/><node id="4" lat="25.001" lon="121.001"/><node id="5" lat="25.002" lon="121.001"/>
        <way id="10"><nd ref="1"/><nd ref="2"/><tag k="railway" v="monorail"/></way>
        <way id="11"><nd ref="1"/><nd ref="2"/><tag k="railway" v="abandoned"/></way>
        <way id="12"><nd ref="3"/><nd ref="4"/><nd ref="5"/><nd ref="3"/><tag k="aeroway" v="terminal"/></way>
        <way id="13"><nd ref="3"/><nd ref="4"/><nd ref="5"/><nd ref="3"/><tag k="building" v="house"/></way>
        </osm>
        """
        let e = try OSMXML.read(Data(xml.utf8))
        XCTAssertEqual(e.ways.map(\.id), [10])
        XCTAssertEqual(e.areas.map(\.kind), [.terminal])
        let net = RoadNetwork(extract: e, profile: .rail)
        XCTAssertEqual(net.edges.first?.roadClass, .monorail)
        XCTAssertTrue(RoadNetwork(extract: e, profile: .car).isEmpty)
    }
}
