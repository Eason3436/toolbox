import XCTest
@testable import AtmosCore

/// 用 2026-12-10 20:40 左右從 CWA 下載、裁切過的真實資料。
final class ParserTests: XCTestCase {
    func testStationObservations() throws {
        let list = try StationParser.observations(Fixture.data("O-A0003-001.json"))
        XCTAssertEqual(list.count, 5)
        let keelung = try XCTUnwrap(list.first { $0.id == "466940" })
        XCTAssertEqual(keelung.name, "基隆")
        XCTAssertEqual(keelung.weather, "陰有雨")
        XCTAssertEqual(keelung.temperature, 18.1)
        XCTAssertEqual(keelung.humidity, 94)
        XCTAssertEqual(keelung.precipitationToday, 34.0)
        XCTAssertEqual(keelung.gust, 11.1)
        XCTAssertEqual(keelung.uvIndex, 0)
        XCTAssertEqual(keelung.observedAt, date("2026-12-10T20:40:00+08:00"))
        XCTAssertEqual(keelung.coordinate.latitude, 25.133314, accuracy: 1e-6)  // 用 WGS84 那組

        // 鞍部的氣壓是 -99：缺值是 nil，不是 0 也不是 -99
        let anbu = try XCTUnwrap(list.first { $0.id == "466910" })
        XCTAssertNil(anbu.pressure)
        XCTAssertEqual(anbu.altitude, 837.6)
    }

    func testAutomaticStationsHaveNoUV() throws {
        let list = try StationParser.observations(Fixture.data("O-A0001-001.json"))
        let xinyi = try XCTUnwrap(list.first { $0.id == "C0AC70" })
        XCTAssertNil(xinyi.uvIndex)
        XCTAssertEqual(xinyi.temperature, 18.3)
        // 社子的陣風 -99 → nil
        XCTAssertNil(list.first { $0.id == "C0A980" }?.gust)
    }

    func testRainGauges() throws {
        let list = try StationParser.rainGauges(Fixture.data("O-A0002-001.json"))
        XCTAssertEqual(list.count, 4)
        let xinyi = try XCTUnwrap(list.first { $0.id == "C0AC70" })
        XCTAssertEqual(xinyi.past10Min, 0.5)
        XCTAssertEqual(xinyi.today, 9.5)
        XCTAssertEqual(xinyi.observedAt, date("2026-12-10T20:50:00+08:00"))
    }

    func testNearestStationRespectsAgeAndDistance() throws {
        let list = try StationParser.observations(Fixture.data("O-A0001-001.json"))
        // 台北 101 附近
        let here = Coordinate(latitude: 25.0339, longitude: 121.5645)
        let now = date("2026-12-10T20:30:00+08:00")
        let m = try XCTUnwrap(StationPicker.nearest(list, to: here, altitude: 10, now: now))
        XCTAssertEqual(m.station.id, "C0AC70")
        XCTAssertLessThan(m.distance, 1000)
        XCTAssertEqual(m.altitudeDifference, 61)
        XCTAssertEqual(m.age, 30 * 60)
        // 觀測太舊就不用
        XCTAssertNil(StationPicker.nearest(list, to: here, now: now.addingTimeInterval(3 * 3600)))
        // 外海找不到 10 公里內的測站
        XCTAssertNil(StationPicker.nearest(list, to: Coordinate(latitude: 24.5, longitude: 123), now: now))
    }

    func testTownshipThreeDay() throws {
        let towns = try ForecastParser.townships(Fixture.data("F-D0047-061.json"))
        XCTAssertEqual(Set(towns.map(\.town)), ["大安區", "信義區"])
        let xinyi = try XCTUnwrap(towns.first { $0.town == "信義區" })
        XCTAssertEqual(xinyi.county, "臺北市")
        XCTAssertEqual(xinyi.geocode, "63000020")
        XCTAssertEqual(xinyi.issuedAt, date("2026-12-10T17:00:00+08:00"))

        // 氣溫、體感是時間點；前段逐 1 小時
        let pts = xinyi.points
        XCTAssertEqual(pts.first?.start, date("2026-12-10T18:00:00+08:00"))
        XCTAssertEqual(pts[1].start.timeIntervalSince(pts[0].start), 3600)
        XCTAssertNotNil(pts[0].temperature)
        XCTAssertNotNil(pts[0].apparentTemperature)
        // 後段變成逐 3 小時：不補值
        XCTAssertEqual(pts.last!.start.timeIntervalSince(pts[pts.count - 2].start), 3 * 3600)

        // 降雨機率、天氣現象是 3 小時時段
        let p = try XCTUnwrap(xinyi.period(at: date("2026-12-10T19:30:00+08:00")))
        XCTAssertEqual(p.end!.timeIntervalSince(p.start), 3 * 3600)
        XCTAssertEqual(p.weather, "短暫陣雨")
        XCTAssertEqual(p.weatherCode, 8)
        XCTAssertNotNil(p.precipitationProbability)
        XCTAssertNotNil(p.summary)
    }

    func testTownshipWeek() throws {
        let towns = try ForecastParser.townships(Fixture.data("F-D0047-063.json"))
        let daan = try XCTUnwrap(towns.first { $0.town == "大安區" })
        let periods = daan.periods
        XCTAssertEqual(periods.count, 15)
        XCTAssertTrue(periods.allSatisfy { $0.end!.timeIntervalSince($0.start) == 12 * 3600 })
        XCTAssertNotNil(periods[0].maxTemperature)
        XCTAssertNotNil(periods[0].minTemperature)
        // 紫外線只有白天的時段有
        XCTAssertEqual(periods.compactMap(\.uvIndex).count, 7)
    }

    func testWindLowerBound() {
        XCTAssertEqual(ForecastEntry.lowerBound(">= 11"), 11)
        XCTAssertEqual(ForecastEntry.lowerBound("3"), 3)
    }

    func testTownshipDatasetIDs() {
        XCTAssertEqual(TownshipDataset.ids(forCounty: "宜蘭縣")?.threeDay, "F-D0047-001")
        XCTAssertEqual(TownshipDataset.ids(forCounty: "台北市")?.threeDay, "F-D0047-061")
        XCTAssertEqual(TownshipDataset.ids(forCounty: "臺北市")?.week, "F-D0047-063")
        XCTAssertEqual(TownshipDataset.ids(forCounty: "新北市")?.threeDay, "F-D0047-069")
        XCTAssertEqual(TownshipDataset.ids(forCounty: "金門縣")?.week, "F-D0047-087")
        XCTAssertNil(TownshipDataset.ids(forCounty: "東京都"))
    }

    func testWarnings() throws {
        let list = try WarningParser.countyWarnings(Fixture.data("W-C0033-001.json"))
        let keelung = list.filter { $0.county == "基隆市" }
        XCTAssertEqual(keelung.count, 1)
        XCTAssertEqual(keelung[0].title, "大雨特報")
        XCTAssertEqual(keelung[0].areas, ["平地"])
        XCTAssertTrue(keelung[0].isActive(at: date("2026-12-10T21:00:00+08:00")))
        XCTAssertFalse(keelung[0].isActive(at: date("2026-12-11T12:00:00+08:00")))
        // 宜蘭影響區域是陣列
        XCTAssertEqual(list.first { $0.county == "宜蘭縣" }?.areas, ["山區", "平地"])
        // 臺東同時有兩種特報（hazards 是陣列）
        XCTAssertGreaterThanOrEqual(list.filter { $0.county == "臺東縣" }.count, 2)
        // 臺北市沒有特報
        XCTAssertTrue(list.filter { $0.county == "臺北市" }.isEmpty)
    }
}
