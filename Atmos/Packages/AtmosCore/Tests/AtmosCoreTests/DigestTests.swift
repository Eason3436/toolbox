import XCTest
@testable import AtmosCore

final class DigestTests: XCTestCase {
    private func town(_ file: String, _ name: String) throws -> TownshipForecast {
        try XCTUnwrap(ForecastParser.townships(Fixture.data(file)).first { $0.town == name })
    }

    func testPointsAndPeriodsAreNotInterpolated() throws {
        let f = try town("F-D0047-061.json", "信義區")
        let now = date("2026-12-10T18:20:00+08:00")
        let pts = ForecastDigest.points(f, now: now)
        XCTAssertFalse(pts.isEmpty)
        XCTAssertTrue(pts.allSatisfy { $0.end == nil && $0.temperature != nil })
        let periods = ForecastDigest.periods(f, now: now)
        XCTAssertEqual(periods.first?.start, date("2026-12-10T18:00:00+08:00"))
        XCTAssertTrue(periods.allSatisfy { $0.end!.timeIntervalSince($0.start) == 3 * 3600 })
        XCTAssertEqual(periods.first?.precipitationProbability, 40)
        XCTAssertEqual(ForecastDigest.nearestPoint(f, now: now) { $0.apparentTemperature != nil }?.apparentTemperature, 20)
    }

    func testWeekDays() throws {
        let w = try town("F-D0047-063.json", "信義區")
        let days = ForecastDigest.days(w)
        XCTAssertGreaterThanOrEqual(days.count, 7)
        // 第一天只有今晚
        XCTAssertNil(days[0].day)
        XCTAssertNotNil(days[0].night)
        XCTAssertEqual(days[0].high, 20)
        XCTAssertNotNil(days[1].day)
        XCTAssertNotNil(days[1].uvIndex)
        XCTAssertTrue(days.allSatisfy { ($0.low ?? 0) <= ($0.high ?? 0) })
    }

    func testTodayRange() throws {
        let f = try town("F-D0047-061.json", "信義區")
        let w = try town("F-D0047-063.json", "信義區")
        let r = try XCTUnwrap(ForecastDigest.todayRange(threeDay: f, week: w, now: date("2026-12-10T18:20:00+08:00")))
        XCTAssertGreaterThanOrEqual(r.high, r.low)
    }

    func testSymbols() {
        XCTAssertEqual(WeatherSymbol.name(weather: "晴"), "sun.max.fill")
        XCTAssertEqual(WeatherSymbol.name(weather: "晴", daytime: false), "moon.stars.fill")
        XCTAssertEqual(WeatherSymbol.name(weather: "多雲時晴"), "cloud.sun.fill")
        XCTAssertEqual(WeatherSymbol.name(weather: "陰短暫陣雨"), "cloud.rain.fill")
        XCTAssertEqual(WeatherSymbol.name(weather: "多雲午後短暫雷陣雨"), "cloud.bolt.rain.fill")
        XCTAssertEqual(WeatherSymbol.name(weather: nil, code: 24), "cloud.fog.fill")
        XCTAssertEqual(WeatherSymbol.kind(weather: "陰"), .overcast)
    }

    func testAddressMatch() {
        XCTAssertEqual(TownDirectory.match(address: "110台灣台北市信義區市府路1號")?.geocode,
                       TownDirectory.named(county: "臺北市", town: "信義區")?.geocode)
        XCTAssertEqual(TownDirectory.match(address: "基隆市中正區中正路")?.county, "基隆市")
        XCTAssertEqual(TownDirectory.match(address: "臺南市東區北門路")?.fullName, "臺南市東區")
        XCTAssertNil(TownDirectory.match(address: "東京都新宿區"))
    }
}

final class RainSummaryTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func forecast(_ state: RainState, onset: (Int, Int)? = nil, end: (Int, Int)? = nil,
                          rates: [Double] = [0, 0, 3, 3, 0, 0], sources: [RainSource] = [.radarExtrapolation],
                          confidence: Confidence = .medium) -> RainForecast {
        let segs = rates.enumerated().map { i, r in
            RainSegment(start: now.addingTimeInterval(Double(i) * 600), end: now.addingTimeInterval(Double(i + 1) * 600), rate: r, accumulation: nil)
        }
        func w(_ p: (Int, Int)?) -> TimeWindow? {
            p.map { TimeWindow(earliest: now.addingTimeInterval(Double($0.0) * 60), latest: now.addingTimeInterval(Double($0.1) * 60)) }
        }
        return RainForecast(issuedAt: now, validUntil: now.addingTimeInterval(3600), resolutionMinutes: 10, segments: segs,
                            onsetWindow: w(onset), endWindow: w(end), state: state, confidence: confidence,
                            sources: sources, cwaAccumulation1h: nil)
    }

    func testApproaching() {
        let s = RainSummary.make(forecast(.approaching, onset: (20, 30)), now: now)
        XCTAssertEqual(s.headline, "約 20–30 分鐘後開始下雨")
        XCTAssertTrue(s.detail.hasPrefix("中雨 · 信心中"))
        XCTAssertEqual(s.compact, "20分")
        XCTAssertEqual(s.countdownTo, now.addingTimeInterval(1200))
    }

    func testImminent() {
        let s = RainSummary.make(forecast(.approaching, onset: (2, 10)), now: now)
        XCTAssertEqual(s.headline, "10 分鐘內開始下雨")
        XCTAssertEqual(s.compact, "5分")
    }

    func testRainingAndEnded() {
        XCTAssertEqual(RainSummary.make(forecast(.raining, end: (40, 50), rates: [1, 1, 1, 1, 0, 0]), now: now).headline, "正在下小雨")
        XCTAssertTrue(RainSummary.make(forecast(.raining, end: (40, 50), rates: [1, 1, 1, 1, 0, 0]), now: now).detail.hasPrefix("約 40–50 分鐘後雨停"))
        XCTAssertEqual(RainSummary.make(forecast(.ended, rates: [0, 0, 0, 0, 0, 0]), now: now).headline, "雨停了")
    }

    func testWindowAlreadyPassed() {
        let f = forecast(.approaching, onset: (10, 20))
        XCTAssertEqual(RainSummary.make(f, now: now.addingTimeInterval(25 * 60)).headline, "預估已經開始下雨")
        let r = forecast(.raining, end: (10, 20), rates: [1, 0, 0, 0, 0, 0])
        XCTAssertEqual(RainSummary.make(r, now: now.addingTimeInterval(25 * 60)).headline, "預估雨已經停了")
    }

    func testQPFOnlyNeverClaimsMinutes() {
        var f = forecast(.dry, sources: [.cwaQPF1h])
        XCTAssertEqual(RainSummary.make(f, now: now).headline, "未來 1 小時預報無雨")
        f.state = .approaching
        f.cwaAccumulation1h = 1.2
        let s = RainSummary.make(f, now: now)
        XCTAssertEqual(s.headline, "未來 1 小時可能下雨")
        XCTAssertNil(s.countdownTo)
        XCTAssertFalse(s.headline.contains("分鐘後"))
    }
}
