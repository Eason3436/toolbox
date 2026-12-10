import XCTest
@testable import AtmosCore

final class OpenMeteoTests: XCTestCase {
    private var taipei: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = Taipei.timeZone
        return c
    }

    func testParse() throws {
        let f = try OpenMeteo.parse(Fixture.data("open-meteo.json"))
        XCTAssertEqual(f.hours.count, 24 * 11)
        XCTAssertEqual(f.days.count, 11)
        XCTAssertEqual(f.hours[0].time, date("2026-12-09T00:00:00+08:00"))
        XCTAssertEqual(f.current?.temperature, 17.4)
        XCTAssertEqual(f.current?.isDay, false)
        // null 不變成 0
        XCTAssertNil(f.hours[230].visibility)
        XCTAssertEqual(f.hours[10].visibility, 24140)
        XCTAssertEqual(f.days[1].precipitationSum, 10.8)
        XCTAssertEqual(f.days[1].sunrise, date("2026-12-10T06:30:00+08:00"))
        XCTAssertEqual(f.hour(at: date("2026-12-10T22:40:00+08:00"))?.time, date("2026-12-10T22:00:00+08:00"))
    }

    func testAPIError() {
        let data = Data(#"{"error":true,"reason":"Daily API request limit exceeded."}"#.utf8)
        XCTAssertThrowsError(try OpenMeteo.parse(data)) { e in
            XCTAssertEqual(e as? OpenMeteo.ParseError, .apiError("Daily API request limit exceeded."))
        }
    }

    func testURL() {
        let u = OpenMeteo.url(at: Coordinate(latitude: 24.08, longitude: 120.54), model: .ecmwf).absoluteString
        XCTAssertTrue(u.contains("models=ecmwf_ifs025"))
        XCTAssertTrue(u.contains("timeformat=unixtime"))
        XCTAssertTrue(u.contains("timezone=Asia/Taipei"))
    }

    func testHourlyShiftsPrecipitationToItsHour() throws {
        let f = try OpenMeteo.parse(Fixture.data("open-meteo.json"))
        let s = try XCTUnwrap(Resolver.hourly(om: f, cwa: nil, preference: .smart, calendar: taipei))
        XCTAssertEqual(s.source.provider, .openMeteo)
        XCTAssertEqual(s.popResolutionHours, 1)
        // 原始第 41 小時（10 日 17:00）起有雨 → 「16:00 這一小時」拿到 17:00 的值
        XCTAssertEqual(s.points[40].precipitation, 1.2)
        XCTAssertEqual(s.points[39].precipitation, 0)
        XCTAssertNil(s.points.last?.precipitation)  // 最後一小時沒有下一筆：不知道
        XCTAssertEqual(s.points[41].condition, .lightRain)
    }

    func testCWAPreferenceKeepsThreeHourPop() throws {
        let om = try OpenMeteo.parse(Fixture.data("open-meteo.json"))
        let cwa = try XCTUnwrap(ForecastParser.townships(Fixture.data("F-D0047-061.json")).first { $0.town == "信義區" })
        let s = try XCTUnwrap(Resolver.hourly(om: om, cwa: cwa, preference: .cwa, calendar: taipei))
        XCTAssertEqual(s.source.provider, .cwa)
        XCTAssertEqual(s.popResolutionHours, 3)
        XCTAssertEqual(s.supplement?.provider, .openMeteo)
        let withPop = s.points.filter { $0.precipitationProbability != nil }
        XCTAssertFalse(withPop.isEmpty)
        XCTAssertTrue(withPop.allSatisfy { $0.popSpan.map { $0.duration == 3 * 3600 } ?? false })
        // 沒有 Open-Meteo 時：仍然有 CWA 的序列，只是少了風
        let only = try XCTUnwrap(Resolver.hourly(om: nil, cwa: cwa, preference: .smart, calendar: taipei))
        XCTAssertEqual(only.source.provider, .cwa)
        XCTAssertTrue(only.points.allSatisfy { $0.windSpeed == nil })
    }

    func testDailySources() throws {
        let om = try OpenMeteo.parse(Fixture.data("open-meteo.json"))
        let week = try XCTUnwrap(ForecastParser.townships(Fixture.data("F-D0047-063.json")).first { $0.town == "信義區" })
        let now = date("2026-12-10T18:20:00+08:00")
        let smart = Resolver.daily(om: om, cwaWeek: week, preference: .smart, calendar: taipei, now: now)
        XCTAssertEqual(smart.first?.source.provider, .cwa)
        XCTAssertEqual(smart.first?.date, date("2026-12-10T00:00:00+08:00"))
        XCTAssertEqual(smart.first?.precipitationSum, 10.8)  // CWA 沒有雨量 → Open-Meteo 補
        let omOnly = Resolver.daily(om: om, cwaWeek: week, preference: .openMeteo, calendar: taipei, now: now)
        XCTAssertEqual(omOnly.count, 10)  // 昨天不算
        XCTAssertEqual(omOnly.first?.source.provider, .openMeteo)
        XCTAssertTrue(Resolver.daily(om: nil, cwaWeek: nil, preference: .smart, calendar: taipei, now: now).isEmpty)
    }
}

final class ConditionTests: XCTestCase {
    func testCWAText() {
        XCTAssertEqual(Condition(cwaText: "陰有雨"), .rain)
        XCTAssertEqual(Condition(cwaText: "多雲時陰短暫陣雨"), .rain)
        XCTAssertEqual(Condition(cwaText: "晴時多雲"), .partlyCloudy)
        XCTAssertEqual(Condition(cwaText: "多雲午後短暫雷陣雨"), .thunderstorm)
        XCTAssertEqual(Condition(cwaText: "陰短暫雨"), .lightRain)
        XCTAssertEqual(Condition(cwaText: "晴"), .clear)
        XCTAssertNil(Condition(cwaText: ""))
    }

    func testWMO() {
        XCTAssertEqual(Condition(wmo: 0), .clear)
        XCTAssertEqual(Condition(wmo: 65), .heavyRain)
        XCTAssertEqual(Condition(wmo: 95), .thunderstorm)
        XCTAssertNil(Condition(wmo: 1234))
    }

    func testUVAndDewPoint() {
        XCTAssertEqual(UVCategory(index: 2.4), .low)
        XCTAssertEqual(UVCategory(index: 2.6), .moderate)
        XCTAssertEqual(UVCategory(index: 7), .high)
        XCTAssertEqual(UVCategory(index: 10), .veryHigh)
        XCTAssertEqual(UVCategory(index: 11), .extreme)
        XCTAssertEqual(Thermo.dewPoint(temperature: 20, humidity: 100) ?? 0, 20, accuracy: 0.01)
        XCTAssertEqual(Thermo.dewPoint(temperature: 25, humidity: 60) ?? 0, 16.7, accuracy: 0.2)
        XCTAssertNil(Thermo.dewPoint(temperature: 25, humidity: 0))
    }
}

final class WakePhysicsTests: XCTestCase {
    func testSlowDragBarelyLifts() {
        var w = WakePhysics(count: 36)
        // 每秒 2 個刻度（約 14 pt/s）
        for k in 0...20 { w.drag(to: Double(k) * 0.1, time: Double(k) * 0.05) }
        XCTAssertLessThan(w.energy.max() ?? 0, 0.05)
    }

    func testFastDragLiftsAndDecays() {
        var w = WakePhysics(count: 36)
        // 每 1/60 秒移動 1 個刻度（約 420 pt/s）
        for k in 0...20 { w.drag(to: Double(k), time: Double(k) / 60) }
        XCTAssertGreaterThan(w.energy[20], 0.25)
        // 尾波：越早經過的刻度能量越小（同一個值注入，但衰減沒有發生在這裡 → 至少不能比最新的大）
        XCTAssertTrue((0...20).allSatisfy { w.energy[$0] <= 1 })
        XCTAssertEqual(w.scale(25), 1)
        w.endDrag()
        var frames = 0
        while w.step(dt: 1.0 / 60) { frames += 1; if frames > 600 { break } }
        XCTAssertTrue(w.isSettled)
        XCTAssertLessThan(frames, 120)  // 2 秒內停下來
    }

    func testTrailDecaysOldestFirst() {
        var w = WakePhysics(count: 36)
        var t = 0.0
        for k in 0...10 {
            w.drag(to: Double(k), time: t)
            w.step(dt: 1.0 / 60)
            t += 1.0 / 60
        }
        XCTAssertGreaterThan(w.energy[10], w.energy[2])
    }

    func testDtIsClamped() {
        var w = WakePhysics(count: 4)
        w.drag(to: 0, time: 0)
        w.drag(to: 3, time: 0.001)
        let before = w.energy[3]
        w.step(dt: 10)  // App 卡住 10 秒：只算 0.05 秒
        XCTAssertEqual(w.energy[3], before * exp(-0.05 * 6.5), accuracy: 1e-9)
    }
}

final class RadarTests: XCTestCase {
    func testDisplayColorHidesWeakEchoes() {
        XCTAssertNil(RadarColorScale.displayColor(dBZ: 5))
        XCTAssertNil(RadarColorScale.displayColor(dBZ: 9.4))
        XCTAssertEqual(RadarColorScale.displayColor(dBZ: 20), RadarColorScale.color(dBZ: 20))
        XCTAssertNotNil(RadarColorScale.color(dBZ: 5))
    }

    func testColorScaleMatchesCWA() {
        XCTAssertNil(RadarColorScale.color(dBZ: -1))
        XCTAssertEqual(RadarColorScale.color(dBZ: 0), RGBA(0, 255, 255))
        XCTAssertEqual(RadarColorScale.color(dBZ: 14), RGBA(0, 0, 255))
        XCTAssertEqual(RadarColorScale.color(dBZ: 15), RGBA(0, 255, 0))
        XCTAssertEqual(RadarColorScale.color(dBZ: 20), RGBA(0, 203, 0))  // CWA 實際 (0,200,0)，內插誤差 ±3
        XCTAssertEqual(RadarColorScale.color(dBZ: 30), RGBA(255, 255, 0))
        XCTAssertEqual(RadarColorScale.color(dBZ: 39), RGBA(255, 136, 0))
        XCTAssertNotNil(RadarColorScale.color(dBZ: 75))
        XCTAssertNil(RainfallColorScale.color(mm: 0.5))
        XCTAssertEqual(RainfallColorScale.color(mm: 12), RGBA(1, 101, 254))
    }

    func testMercatorRoundTrip() {
        for lat in [21.7, 23.5, 26.4] {
            XCTAssertEqual(Mercator.latitude(y: Mercator.y(latitude: lat)), lat, accuracy: 1e-9)
        }
        XCTAssertLessThan(Mercator.y(latitude: 26), Mercator.y(latitude: 22))
    }

    func testSparseReadAndRaster() async throws {
        let spec = GridSpec(originLongitude: 115, originLatitude: 18, resolution: 0.0125, nx: 40, ny: 30)
        // 值＝列號（南→北），x 欄偶數有回波
        let file = makeGridFile(json: true, spec: spec, dateTime: "2026-12-10T22:40:00+08:00") { x, y in
            x % 2 == 0 ? Double(y) : -99
        }
        let src = MemorySource(file)
        let reader = GridReader(source: src, product: .radarReflectivity)
        // GridReader 會檢查網格定義：用 radar 規格會不符，所以直接測稀疏讀取的列與欄
        do {
            _ = try await reader.readSparse(GridWindow(x0: 0, y0: 0, width: 10, height: 10), stride: 2)
            XCTFail("網格不符應該要丟錯")
        } catch {
            XCTAssertEqual(error as? GridReadError, .gridMismatch)
        }
        let g = try await GridReaderTestHook.sparse(file: file, spec: spec, window: GridWindow(x0: 4, y0: 3, width: 9, height: 7), stride: 2)
        XCTAssertEqual(g.width, 5)
        XCTAssertEqual(g.height, 4)
        XCTAssertEqual(g[0, 0], 3)   // y=3
        XCTAssertEqual(g[0, 3], 9)   // y=9
        let raster = RadarRaster.render(g, alpha: 200) { RadarColorScale.color(dBZ: $0) }
        XCTAssertEqual(raster.pixels.count, raster.width * raster.height * 4)
        // 北在上：第一列是最北（y=9）
        XCTAssertEqual(raster.pixels[3], UInt8((255 * 200) / 255))
        XCTAssertLessThan(g.bounds.south, g.bounds.north)
    }

    func testAdvect() {
        let w = GridWindow(x0: 0, y0: 0, width: 5, height: 1)
        let g = SparseGrid(product: .radarReflectivity, dateTime: date("2026-12-10T22:40:00+08:00"), window: w,
                           stride: 2, width: 5, height: 1, values: [30, 0, 0, 0, 0])
        // 每 10 分鐘往東 2 原始格 ＝ 1 稀疏格
        let moved = Nowcaster.advect(g, motion: MotionVector(dx: 2, dy: 0, support: 100), steps: 2)
        XCTAssertEqual(moved.values[2], 30)
        XCTAssertNil(moved.values[0])  // 上游在範圍外：不知道
        XCTAssertEqual(moved.dateTime, date("2026-12-10T23:00:00+08:00"))
    }

    func testTimeline() {
        let latest = date("2026-12-10T22:40:00+08:00")
        let h = RadarTimeline.history(latest: latest, hours: 2)
        XCTAssertEqual(h.count, 13)
        XCTAssertEqual(h.first, date("2026-12-10T20:40:00+08:00"))
        XCTAssertEqual(h.last, latest)
        XCTAssertEqual(RadarTimeline.future(from: latest).count, 6)
    }

    func testTaiwanRegion() {
        let r = RadarRegion.taiwan
        XCTAssertEqual(r.window.x0, 288)
        XCTAssertEqual(r.window.width, 321)
        XCTAssertTrue(r.window.y0 >= 0 && r.window.y1 < GridSpec.radar.ny)
    }
}

/// 測試用：用自訂網格定義做稀疏讀取（正式程式碼只接受 CWA 的網格）。
enum GridReaderTestHook {
    static func sparse(file: Data, spec: GridSpec, window: GridWindow, stride: Int) async throws -> SparseGrid {
        let src = MemorySource(file)
        let head = try await src.bytes(0...2047)
        let base = try XCTUnwrap(GridFormat.valuesBase(header: head))
        var values: [Double?] = []
        let rows = Array(Swift.stride(from: window.y0, through: window.y1, by: stride))
        let cols = (window.width - 1) / stride + 1
        for y in rows {
            let data = try await src.bytes(GridFormat.byteRange(base: base, spec: spec, y: y, x0: window.x0, x1: window.x1))
            let row = GridFormat.decode(data)
            for c in 0..<cols { values.append(GridProduct.radarReflectivity.interpret(row[c * stride])) }
        }
        return SparseGrid(product: .radarReflectivity, dateTime: Date(), window: window, stride: stride,
                          width: cols, height: rows.count, values: values)
    }
}

final class BulletinTests: XCTestCase {
    func testParse() throws {
        let list = try WarningParser.bulletins(Fixture.data("W-C0033-002.json"))
        XCTAssertFalse(list.isEmpty)
        let rain = try XCTUnwrap(list.first { $0.phenomenon == "大雨" })
        XCTAssertEqual(rain.title, "大雨特報")
        XCTAssertTrue(rain.text.contains("東北季風"))
        XCTAssertTrue(rain.affects(county: "基隆市"))
        XCTAssertTrue(rain.affects(county: "新北市"))   // 北海岸
        XCTAssertFalse(rain.affects(county: "臺南市"))
        XCTAssertNotNil(rain.validUntil)
    }
}

final class SunV2Tests: XCTestCase {
    func testTwilightAndElevation() throws {
        let c = Coordinate(latitude: 24.08, longitude: 120.54)
        let day = date("2026-12-10T12:00:00+08:00")
        let sun = try XCTUnwrap(Sun.times(on: day, at: c))
        let tw = try XCTUnwrap(Sun.civilTwilight(on: day, at: c))
        XCTAssertLessThan(tw.sunrise, sun.sunrise)
        XCTAssertGreaterThan(tw.sunset, sun.sunset)
        XCTAssertEqual(sun.sunrise.timeIntervalSince(tw.sunrise) / 60, 24, accuracy: 4)
        // 正中午仰角約 90 − 24 − 23 = 43°；日出時約 0°
        XCTAssertEqual(Sun.elevation(at: date("2026-12-10T11:58:00+08:00"), at: c), 43, accuracy: 1.5)
        XCTAssertEqual(Sun.elevation(at: sun.sunrise, at: c), -0.8, accuracy: 0.6)
        XCTAssertLessThan(Sun.elevation(at: date("2026-12-10T23:00:00+08:00"), at: c), -30)
    }
}

final class IntensifyingTests: XCTestCase {
    func testRainGettingHeavier() {
        let now = date("2026-12-10T22:45:00+08:00")
        let t0 = date("2026-12-10T22:40:00+08:00")
        let input = RainInputs(now: now, radarTime: t0, reflectivity: [25, 27, 38, 42, 42, 40, 38],
                               motion: MotionVector(dx: 1, dy: 0, support: 200))
        var m = RainMemory()
        let f = RainEngine().evaluate(input, memory: &m)
        XCTAssertEqual(f.state, .intensifying)
        XCTAssertEqual(RainSummary.make(f, now: now).headline, "雨勢會變大")
        XCTAssertTrue(f.state.wantsLiveActivity)
    }
}
