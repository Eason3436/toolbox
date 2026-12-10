import XCTest
@testable import AtmosCore

final class AirQualityTests: XCTestCase {
    /// 2026-12-10 20:00 的真實資料（6 站）。
    func testRealSnapshot() throws {
        let list = try AirQualityParser.snapshots(Fixture.data("aqx_p_432.json"))
        XCTAssertEqual(list.count, 6)
        let datong = try XCTUnwrap(list.first { $0.stationName == "大同" })
        XCTAssertEqual(datong.aqi, 48)
        XCTAssertEqual(datong.category, .good)
        XCTAssertEqual(datong.status, "良好")
        XCTAssertNil(datong.mainPollutant)  // AQI ≤ 50 時沒有指標污染物
        XCTAssertEqual(datong.value(.pm25), 5)
        XCTAssertEqual(datong.observedAt, date("2026-12-10T20:00:00+08:00"))
        XCTAssertEqual(PollutantKind.co.unit, "ppm")
    }

    func testMissingValuesAreNotZero() throws {
        let json = """
        [{"sitename":"測試","county":"臺北市","aqi":"","pollutant":"","status":"設備維護","pm2.5":"-","pm10":"ND",
          "o3":"x","co":"0.3","publishtime":"2026/12/10 20:00:00","longitude":"121.5","latitude":"25.0","siteid":"999"}]
        """
        let s = try XCTUnwrap(AirQualityParser.snapshots(Data(json.utf8)).first)
        XCTAssertNil(s.aqi)
        XCTAssertNil(s.category)
        XCTAssertNil(s.value(.pm25))
        XCTAssertNil(s.value(.pm10))
        XCTAssertNil(s.value(.o3))
        XCTAssertEqual(s.value(.co), 0.3)
        // 沒有 AQI 的站不會被選成「最近的測站」
        XCTAssertNil(AirQualityParser.nearest([s], to: Coordinate(latitude: 25, longitude: 121.5)))
    }

    func testCategories() {
        XCTAssertEqual(AQICategory(aqi: 50), .good)
        XCTAssertEqual(AQICategory(aqi: 51), .moderate)
        XCTAssertEqual(AQICategory(aqi: 101), .sensitive)
        XCTAssertEqual(AQICategory(aqi: 151), .unhealthy)
        XCTAssertEqual(AQICategory(aqi: 201), .veryUnhealthy)
        XCTAssertEqual(AQICategory(aqi: 301), .hazardous)
    }

    func testNearest() throws {
        let list = try AirQualityParser.snapshots(Fixture.data("aqx_p_432.json"))
        let r = try XCTUnwrap(AirQualityParser.nearest(list, to: Coordinate(latitude: 25.0339, longitude: 121.5645)))
        XCTAssertEqual(r.snapshot.stationName, "松山")
        XCTAssertLessThan(r.distance, 3000)
    }
}
