import XCTest
@testable import FootprintCore

final class ParsingTests: XCTestCase {
    func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/" + name, withExtension: nil))
        return try Data(contentsOf: url)
    }

    // MARK: 時間

    func testISOTimeVariants() throws {
        let base = try XCTUnwrap(ISOTime.parse("2026-06-24T00:01:00Z")).timeIntervalSince1970
        XCTAssertEqual(ISOTime.parse("2026-06-24T09:01:00+09:00")?.timeIntervalSince1970, base)
        XCTAssertEqual(ISOTime.parse("2026-06-24T09:01:00.000+09:00")?.timeIntervalSince1970, base)
        XCTAssertEqual(ISOTime.parse("2026-06-24T00:01:00.5Z")?.timeIntervalSince1970, base + 0.5)
        XCTAssertEqual(ISOTime.parse("2026-06-23T20:01:00-04:00")?.timeIntervalSince1970, base)
        XCTAssertNil(ISOTime.parse("yesterday"))
        XCTAssertEqual(ISOTime.format(Date(timeIntervalSince1970: base)), "2026-06-24T00:01:00Z")
        XCTAssertEqual(ISOTime.format(Date(timeIntervalSince1970: base + 300), likeTemplate: "2026-06-24T09:01:00.000+09:00"),
                       "2026-06-24T09:06:00.000+09:00")
        XCTAssertEqual(ISOTime.dayString(Date(timeIntervalSince1970: base), timeZone: TimeZone(secondsFromGMT: 9 * 3600)!), "2026-06-24")
        XCTAssertEqual(ISOTime.dayString(Date(timeIntervalSince1970: base), timeZone: TimeZone(secondsFromGMT: -5 * 3600)!), "2026-06-23")
    }

    // MARK: GPX

    let sampleGPX = """
    <?xml version="1.0" encoding="UTF-8"?>
    <gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
      <trk><name>2026-06-24</name><trkseg>
        <trkpt lat="26.2147" lon="127.6845"><ele>12.5</ele><time>2026-06-24T00:01:00Z</time></trkpt>
        <trkpt lat="26.2150" lon="127.6850"><time>2026-06-24T09:02:00.000+09:00</time></trkpt>
        <trkpt lat="26.2155" lon="127.6855"></trkpt>
      </trkseg></trk>
    </gpx>
    """

    func testGPXReadKeepsTimeTextAndSkipsUntimed() throws {
        let r = try GPX.read(Data(sampleGPX.utf8))
        XCTAssertEqual(r.skippedWithoutTime, 1)
        let points = r.document.allPoints
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[1].timeText, "2026-06-24T09:02:00.000+09:00")
        XCTAssertEqual(points[0].elevation, 12.5)
        XCTAssertEqual(r.document.tracks.first?.name, "2026-06-24")
    }

    func testGPXRoundTripPreservesOriginalTimesAndMarks() throws {
        var doc = try GPX.read(Data(sampleGPX.utf8)).document
        var p = doc.tracks[0].segments[0].points[1]
        p.originalCoordinate = p.coordinate
        p.coordinate = Coordinate(latitude: 26.2151, longitude: 127.6851)
        doc.tracks[0].segments[0].points[1] = p
        doc.tracks[0].segments[0].points.insert(
            TrackPoint(coordinate: Coordinate(latitude: 26.2149, longitude: 127.6848),
                       time: ISOTime.parse("2026-06-24T00:01:30Z")!, kind: .inferred), at: 1)
        let data = GPX.write(doc)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("<time>2026-06-24T09:02:00.000+09:00</time>"))
        XCTAssertTrue(text.contains("<repair:status>inferred</repair:status>"))
        XCTAssertTrue(text.contains("<repair:status>snapped</repair:status>"))
        let back = try GPX.read(data).document.allPoints
        XCTAssertEqual(back.map(\.kind), [.original, .inferred, .original])
        XCTAssertEqual(back[2].timeText, "2026-06-24T09:02:00.000+09:00")
        XCTAssertEqual(back[2].originalCoordinate?.latitude ?? 0, 26.2150, accuracy: 1e-7)
        // 不加標記：一般 GPX
        let plain = String(decoding: GPX.write(doc, options: GPX.WriteOptions(includeRepairTags: false)), as: UTF8.self)
        XCTAssertFalse(plain.contains("repair:"))
    }

    func testGPXRejectsOtherXML() {
        XCTAssertThrowsError(try GPX.read(Data("<html><body/></html>".utf8)))
    }

    // MARK: Google 時間軸

    func testDeviceTimelineArray() throws {
        let json = """
        [
          {"endTime":"2026-06-24T09:19:00.000+09:00","startTime":"2026-06-24T09:01:00.000+09:00",
           "activity":{"probability":"0.97","end":"geo:26.215500,127.688500","topCandidate":{"type":"in passenger vehicle","probability":"0.85"},
                       "distanceMeters":"4200.0","start":"geo:26.206300,127.650500"}},
          {"endTime":"2026-06-24T09:19:00.000+09:00","startTime":"2026-06-24T09:01:00.000+09:00",
           "timelinePath":[{"point":"geo:26.206300,127.650500","durationMinutesOffsetFromStartTime":"0"},
                           {"point":"geo:26.210000,127.670000","durationMinutesOffsetFromStartTime":"7"}]},
          {"endTime":"2026-06-24T09:40:00.000+09:00","startTime":"2026-06-24T09:19:00.000+09:00",
           "visit":{"hierarchyLevel":"0","probability":"0.9","topCandidate":{"placeLocation":"geo:26.215500,127.688500","probability":"0.8"}}}
        ]
        """
        let doc = try GoogleTimeline.read(Data(json.utf8))
        XCTAssertEqual(doc.activities.count, 1)
        XCTAssertEqual(doc.activities[0].mode, .car)
        XCTAssertEqual(doc.activities[0].probability, 0.85, accuracy: 1e-9)
        let pts = doc.allPoints
        // 起點（路徑與活動同一秒只留一個）、7 分鐘的路徑點、終點、停留結束
        XCTAssertEqual(pts.map(\.timeText), ["2026-06-24T09:01:00.000+09:00", "2026-06-24T09:08:00.000+09:00",
                                             "2026-06-24T09:19:00.000+09:00", "2026-06-24T09:40:00.000+09:00"])
        XCTAssertEqual(doc.tracks.map(\.name), ["2026-06-24"])
    }

    func testSemanticSegments() throws {
        let json = """
        {"semanticSegments":[
          {"startTime":"2026-06-24T09:00:00.000+09:00","endTime":"2026-06-24T09:30:00.000+09:00",
           "timelinePath":[{"point":"26.2063°, 127.6505°","time":"2026-06-24T09:00:00.000+09:00"},
                           {"point":"26.2100°, 127.6700°","time":"2026-06-24T09:05:00.000+09:00"}]},
          {"startTime":"2026-06-24T09:00:00.000+09:00","endTime":"2026-06-24T09:30:00.000+09:00",
           "activity":{"start":{"latLng":"26.2063°, 127.6505°"},"end":{"latLng":"26.2155°, 127.6885°"},
                       "distanceMeters":4200,"topCandidate":{"type":"WALKING","probability":0.9}}}],
         "rawSignals":[{"position":{"LatLng":"26.2080°, 127.6600°","accuracyMeters":12,"timestamp":"2026-06-24T09:02:30.000+09:00"}},
                       {"position":{"LatLng":"26.3000°, 127.7000°","accuracyMeters":900,"timestamp":"2026-06-24T09:03:30.000+09:00"}}]}
        """
        let doc = try GoogleTimeline.read(Data(json.utf8))
        XCTAssertEqual(doc.activities.first?.mode, .walking)
        XCTAssertEqual(doc.allPoints.count, 4) // 兩個路徑點＋精確的原始訊號＋活動終點（不精確的不用）
        XCTAssertEqual(doc.allPoints[1].coordinate.latitude, 26.2080, accuracy: 1e-9)
    }

    func testRecordsAndTimelineObjects() throws {
        let records = """
        {"locations":[{"latitudeE7":262063000,"longitudeE7":1276505000,"accuracy":10,"timestamp":"2026-06-24T00:00:00Z"},
                      {"latitudeE7":262100000,"longitudeE7":1276700000,"accuracy":10,"timestampMs":"1782259500000"}]}
        """
        let r = try GoogleTimeline.read(Data(records.utf8))
        XCTAssertEqual(r.pointCount, 2)
        XCTAssertEqual(r.allPoints[0].coordinate.longitude, 127.6505, accuracy: 1e-9)

        let objects = """
        {"timelineObjects":[{"activitySegment":{"startLocation":{"latitudeE7":262063000,"longitudeE7":1276505000},
          "endLocation":{"latitudeE7":262155000,"longitudeE7":1276885000},
          "duration":{"startTimestamp":"2026-06-24T00:00:00Z","endTimestamp":"2026-06-24T00:20:00Z"},
          "activityType":"IN_PASSENGER_VEHICLE","confidence":"HIGH",
          "simplifiedRawPath":{"points":[{"latE7":262100000,"lngE7":1276700000,"timestamp":"2026-06-24T00:08:00Z"}]}}}]}
        """
        let o = try GoogleTimeline.read(Data(objects.utf8))
        XCTAssertEqual(o.activities.first?.mode, .car)
        XCTAssertEqual(o.activities.first?.probability, 0.9)
        XCTAssertEqual(o.pointCount, 3)
    }

    func testTravelModeNames() {
        XCTAssertEqual(TravelMode.parse("IN_PASSENGER_VEHICLE"), .car)
        XCTAssertEqual(TravelMode.parse("in passenger vehicle"), .car)
        XCTAssertEqual(TravelMode.parse("MOTORCYCLING"), .motorcycling)
        XCTAssertEqual(TravelMode.parse("in bus").profile, .car)
        XCTAssertNil(TravelMode.parse("FLYING").profile)
        XCTAssertNil(TravelMode.parse("IN_FERRY").profile)
        // 軌道交通用軌道路網，不會用道路。
        XCTAssertEqual(TravelMode.parse("IN_TRAIN").profile, .rail)
        XCTAssertEqual(TravelMode.parse("IN_SUBWAY"), .subway)
        XCTAssertEqual(TravelMode.parse("IN_HIGH_SPEED_TRAIN"), .highSpeedRail)
        XCTAssertEqual(TravelMode.parse("in monorail"), .monorail)
        XCTAssertEqual(TravelMode.parse("IN_TRAM").profile, .rail)
        XCTAssertNil(TravelMode.parse("IN_CABLE_CAR").profile)
        XCTAssertNil(TravelMode.parse("STILL").profile)
        XCTAssertEqual(TravelMode.parse("whatever"), .unknown)
        // 每種軌道交通只走自己的軌道
        XCTAssertNil(TravelMode.subway.railWeights?[.highSpeedRail])
        XCTAssertEqual(TravelMode.monorail.railWeights?.keys.map { $0 }, [.monorail])
        XCTAssertNil(TravelMode.car.railWeights)
    }

    // MARK: 解壓

    func testInflateDynamicStoredAndGzip() throws {
        let source = try fixture("deflate-source.txt")
        XCTAssertEqual(try Inflate.zlib(try fixture("deflate-dynamic.zlib")), [UInt8](source))
        XCTAssertEqual(try Inflate.zlib(try fixture("deflate-dynamic.zlib"), expectedSize: source.count), [UInt8](source))
        XCTAssertEqual(try Inflate.zlib(try fixture("deflate-stored.zlib")), [UInt8](source.prefix(3000)))
        XCTAssertEqual(try Inflate.gzip(try fixture("deflate-source.txt.gz")), [UInt8](source))
        XCTAssertThrowsError(try Inflate.zlib(Data([0x78, 0x9C, 0xFF, 0xFF, 0xFF])))
    }

    // MARK: OSM

    func testPBFReadsRealExtract() throws {
        let data = try fixture("naha-kokusai.osm.pbf")
        let all = try OSMPBF.read(data: data, bounds: nil)
        // osmium fileinfo：3355 個節點、691 條路（都是 highway，其中 2 條是 area=yes 的廣場，不算道路）、60 個紅綠燈
        XCTAssertEqual(all.nodes.count, 3355)
        XCTAssertEqual(all.ways.count, 689)
        XCTAssertEqual(all.signals.count, 60)
        // 範圍過濾
        let box = BoundingBox(minLatitude: 26.214, minLongitude: 127.684, maxLatitude: 26.216, maxLongitude: 127.687)
        let part = try OSMPBF.read(data: data, bounds: box)
        XCTAssertLessThan(part.nodes.count, all.nodes.count)
        XCTAssertTrue(part.nodes.values.allSatisfy(box.contains))
        XCTAssertFalse(part.ways.isEmpty)
    }

    func testOSMXML() throws {
        let xml = """
        <osm version="0.6">
          <node id="1" lat="25.0" lon="121.0"><tag k="highway" v="traffic_signals"/></node>
          <node id="2" lat="25.0" lon="121.001"/>
          <node id="3" lat="25.001" lon="121.001"/>
          <way id="10"><nd ref="1"/><nd ref="2"/><nd ref="3"/><tag k="highway" v="residential"/><tag k="name" v="x"/></way>
          <way id="11"><nd ref="1"/><nd ref="3"/><tag k="building" v="yes"/></way>
        </osm>
        """
        let e = try OSMXML.read(Data(xml.utf8))
        XCTAssertEqual(e.nodes.count, 3)
        XCTAssertEqual(e.ways.map(\.id), [10])
        XCTAssertNil(e.ways[0].tags["name"])
        XCTAssertEqual(e.signals, [1])
    }
}

final class CoverageTests: XCTestCase {
    func testCorridorTilesAndFilteredPBF() throws {
        let t = ISOTime.parse("2026-06-24T00:00:00Z")!
        let pts = [TrackPoint(coordinate: Coordinate(latitude: 26.2147, longitude: 127.6845), time: t),
                   TrackPoint(coordinate: Coordinate(latitude: 26.2163, longitude: 127.6905), time: t.addingTimeInterval(600))]
        let doc = FootprintDocument(tracks: [FootprintTrack(name: nil, segments: [TrackSegment(points: pts)])])
        let tiles = CoverageTiles(document: doc, size: 0.002, margin: 150)
        XCTAssertTrue(tiles.contains(latitude: 26.2155, longitude: 127.6875)) // 兩點連線中間
        XCTAssertFalse(tiles.contains(latitude: 26.2110, longitude: 127.6935))
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/naha-kokusai.osm.pbf", withExtension: nil))
        let all = try OSMPBF.read(url: url, bounds: nil)
        let corridor = try OSMPBF.read(url: url, bounds: nil, area: tiles)
        XCTAssertLessThan(corridor.nodes.count, all.nodes.count)
        XCTAssertGreaterThan(corridor.nodes.count, 100)
        XCTAssertTrue(corridor.nodes.values.allSatisfy { tiles.contains(latitude: $0.latitude, longitude: $0.longitude) })
        XCTAssertGreaterThanOrEqual(tiles.coarsened(to: 0.05).count, 1)
        XCTAssertTrue(OverpassQuery.roads(in: tiles.boxes[0]).hasPrefix("[out:xml]"))
    }
}
