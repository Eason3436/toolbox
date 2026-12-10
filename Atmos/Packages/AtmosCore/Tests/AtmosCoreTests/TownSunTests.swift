import XCTest
@testable import AtmosCore

final class TownTests: XCTestCase {
    func testDirectoryLoaded() {
        XCTAssertEqual(TownDirectory.all.count, 368)
        XCTAssertEqual(Set(TownDirectory.all.map(\.county)).count, 22)
    }

    func testNamedNormalizesTai() {
        XCTAssertEqual(TownDirectory.named(county: "台北市", town: "大安區")?.geocode, "63000030")
        XCTAssertNil(TownDirectory.named(county: "臺北市", town: "板橋區"))
    }

    func testNearest() throws {
        // 台北 101 → 信義區
        let t = try XCTUnwrap(TownDirectory.nearest(to: Coordinate(latitude: 25.0339, longitude: 121.5645)))
        XCTAssertEqual(t.fullName, "臺北市信義區")
        XCTAssertNotNil(TownDirectory.nearest(to: Coordinate(latitude: 22.62, longitude: 120.30)))  // 高雄
        XCTAssertNil(TownDirectory.nearest(to: Coordinate(latitude: 35.68, longitude: 139.69)))     // 東京
    }

    func testSearch() {
        XCTAssertTrue(TownDirectory.search("板橋").contains { $0.fullName == "新北市板橋區" })
        XCTAssertEqual(TownDirectory.search("台北市").count, 12)
    }

    func testEveryCountyHasDatasets() {
        for county in Set(TownDirectory.all.map(\.county)) {
            XCTAssertNotNil(TownshipDataset.ids(forCounty: county), county)
        }
    }
}

final class SunTests: XCTestCase {
    private func hm(_ d: Date) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = Taipei.timeZone
        let c = cal.dateComponents([.hour, .minute], from: d)
        return c.hour! * 60 + c.minute!
    }

    /// CWA 天文資料（A-B0062-001）：臺北 2026-12-10 日出 06:28、日落 17:05；6/21 05:05、18:47。
    func testMatchesCWA() throws {
        let taipei = Coordinate(latitude: 25.0375, longitude: 121.5637)
        let dec = try XCTUnwrap(Sun.times(on: date("2026-12-10T12:00:00+08:00"), at: taipei))
        XCTAssertEqual(Double(hm(dec.sunrise)), 6 * 60 + 28, accuracy: 2)
        XCTAssertEqual(Double(hm(dec.sunset)), 17 * 60 + 5, accuracy: 2)
        let jun = try XCTUnwrap(Sun.times(on: date("2026-06-21T03:00:00+08:00"), at: taipei))
        XCTAssertEqual(Double(hm(jun.sunrise)), 5 * 60 + 5, accuracy: 2)
        XCTAssertEqual(Double(hm(jun.sunset)), 18 * 60 + 47, accuracy: 2)
        // 高雄 12/10 日落 17:15
        let ks = try XCTUnwrap(Sun.times(on: date("2026-12-10T23:30:00+08:00"), at: Coordinate(latitude: 22.627, longitude: 120.301)))
        XCTAssertEqual(Double(hm(ks.sunset)), 17 * 60 + 15, accuracy: 2)
    }

    func testDaytime() {
        let taipei = Coordinate(latitude: 25.0375, longitude: 121.5637)
        XCTAssertTrue(Sun.isDaytime(date("2026-12-10T12:00:00+08:00"), at: taipei))
        XCTAssertFalse(Sun.isDaytime(date("2026-12-10T21:00:00+08:00"), at: taipei))
        XCTAssertFalse(Sun.isDaytime(date("2026-12-10T05:00:00+08:00"), at: taipei))
    }
}
