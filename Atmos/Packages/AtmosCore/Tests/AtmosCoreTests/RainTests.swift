import XCTest
@testable import AtmosCore

final class NowcastTests: XCTestCase {
    func testZR() {
        XCTAssertEqual(ReflectivityRain.rate(dBZ: 10), 0)
        // Marshall–Palmer：23 dBZ ≈ 1 mm/h、40 dBZ ≈ 11.5 mm/h
        XCTAssertEqual(ReflectivityRain.rate(dBZ: 23), 1.0, accuracy: 0.1)
        XCTAssertEqual(ReflectivityRain.rate(dBZ: 40), 11.5, accuracy: 0.3)
        XCTAssertEqual(ReflectivityRain.dBZ(rate: ReflectivityRain.rate(dBZ: 35)), 35, accuracy: 1e-9)
    }

    func testIntensityIsAppDefined() {
        XCTAssertEqual(RainIntensity(rate: 0.2), .none)
        XCTAssertEqual(RainIntensity(rate: 1), .light)
        XCTAssertEqual(RainIntensity(rate: 5), .moderate)
        XCTAssertEqual(RainIntensity(rate: 20), .heavy)
        XCTAssertEqual(RainIntensity(rate: 80), .violent)
    }

    /// 一團雨每 10 分鐘往東 3 格、往北 1 格。
    private func blobFrame(at t: Int, window: GridWindow) -> GridSlice {
        var v: [Double?] = []
        let cx = Double(window.x0 + 20 + 3 * t), cy = Double(window.y0 + 30 + t)
        for y in window.y0...window.y1 {
            for x in window.x0...window.x1 {
                let d = hypot(Double(x) - cx, Double(y) - cy)
                v.append(d < 6 ? 45 - d * 3 : 0)
            }
        }
        return GridSlice(product: .radarReflectivity, dateTime: Date(timeIntervalSince1970: Double(t) * 600),
                         window: window, values: v)
    }

    func testMotionAndAdvection() throws {
        let window = GridWindow(x0: 100, y0: 200, width: 81, height: 81)
        let prev = blobFrame(at: 0, window: window)
        let cur = blobFrame(at: 3, window: window)
        let m = try XCTUnwrap(Nowcaster.motion(previous: prev, current: cur, minutesApart: 30))
        XCTAssertEqual(m.dx, 3, accuracy: 0.01)
        XCTAssertEqual(m.dy, 1, accuracy: 0.01)

        // 現在雨團中心在 (129, 233)；它東邊 9 格、北邊 3 格的點，30 分鐘後會在雨團中心
        let target = GridCell(x: 138, y: 236)
        let series = Nowcaster.reflectivitySeries(current: cur, motion: m, at: target, radius: 0)
        XCTAssertEqual(series.count, 7)
        XCTAssertEqual(series[0], 0)          // 現在沒雨
        XCTAssertEqual(series[3], 45)         // 30 分鐘後最強
        XCTAssertEqual(series[6], 0)          // 60 分鐘後雨團過去了
    }

    func testNoEchoMeansNoMotion() {
        let window = GridWindow(x0: 0, y0: 0, width: 60, height: 60)
        let empty = GridSlice(product: .radarReflectivity, dateTime: Date(), window: window,
                              values: Array(repeating: 0, count: 3600))
        XCTAssertNil(Nowcaster.motion(previous: empty, current: empty, minutesApart: 30))
    }

    func testUpstreamOutsideWindowIsUnknown() {
        let window = GridWindow(x0: 0, y0: 0, width: 20, height: 20)
        let slice = GridSlice(product: .radarReflectivity, dateTime: Date(), window: window,
                              values: Array(repeating: 30, count: 400))
        let s = Nowcaster.reflectivitySeries(current: slice, motion: MotionVector(dx: 5, dy: 0, support: 999),
                                             at: GridCell(x: 10, y: 10), radius: 0)
        XCTAssertNotNil(s[2])
        XCTAssertNil(s[3])  // 來源在裁切範圍外：不知道，不是沒雨
    }
}

final class RainEngineTests: XCTestCase {
    let t0 = date("2026-12-10T20:40:00+08:00")
    var now: Date { t0.addingTimeInterval(8 * 60) }  // 雷達資料晚 8 分鐘
    let good = MotionVector(dx: 3, dy: 1, support: 500)

    func input(_ dbz: [Double?], gauge: Double? = nil, at now: Date? = nil) -> RainInputs {
        RainInputs(now: now ?? self.now, radarTime: t0, reflectivity: dbz, motion: good,
                   gauge10Min: gauge, gaugeTime: gauge == nil ? nil : t0.addingTimeInterval(5 * 60))
    }

    func testDry() {
        var mem = RainMemory()
        let f = RainEngine().evaluate(input([0, 0, 0, 5, 10, 0, 0]), memory: &mem)
        XCTAssertEqual(f.state, .dry)
        XCTAssertNil(f.onsetWindow)
        XCTAssertEqual(f.resolutionMinutes, 10)
        // 已經過去的時段被裁掉：第一段從 now 開始
        XCTAssertEqual(f.segments.first?.start, now)
        XCTAssertEqual(f.segments.count, 6)
        XCTAssertFalse(f.state.wantsLiveActivity)
    }

    func testApproachingGivesWindowNotMinute() throws {
        var mem = RainMemory()
        let f = RainEngine().evaluate(input([0, 0, 0, 35, 40, 40, 38]), memory: &mem)
        XCTAssertEqual(f.state, .approaching)
        let w = try XCTUnwrap(f.onsetWindow)
        // 第 3 段（20–30 分）兩端平均已經 > 門檻：給 10 分鐘的區間
        XCTAssertEqual(w.earliest, t0.addingTimeInterval(20 * 60))
        XCTAssertEqual(w.latest.timeIntervalSince(w.earliest), 600)
        XCTAssertEqual(f.confidence, .high)
        XCTAssertTrue(f.state.wantsLiveActivity)
    }

    func testRainingThenEasingThenEnded() {
        let engine = RainEngine()
        var mem = RainMemory()
        var f = engine.evaluate(input([40, 40, 42, 41, 40, 39, 40], gauge: 1.5), memory: &mem)
        XCTAssertEqual(f.state, .raining)
        XCTAssertNil(f.endWindow)

        // 雨區要過去了：有雨停窗口 → 減弱
        f = engine.evaluate(input([38, 30, 10, 0, 0, 0, 0], gauge: 0.5), memory: &mem)
        XCTAssertEqual(f.state, .easing)
        XCTAssertNotNil(f.endWindow)

        // 第一次乾：還不宣告雨停
        f = engine.evaluate(input([0, 0, 0, 0, 0, 0, 0], gauge: 0), memory: &mem)
        XCTAssertEqual(f.state, .easing)
        // 第二次乾：雨停
        f = engine.evaluate(input([0, 0, 0, 0, 0, 0, 0], gauge: 0), memory: &mem)
        XCTAssertEqual(f.state, .ended)
        XCTAssertTrue(f.state.wantsLiveActivity)  // 「雨停了」留一下

        // 30 分鐘後回到無雨，即時動態可以結束
        f = engine.evaluate(input([0, 0, 0, 0, 0, 0, 0], at: now.addingTimeInterval(31 * 60)), memory: &mem)
        // 資料時間沒更新 → 39 分鐘前的雷達已經過期
        XCTAssertEqual(f.state, .stale)
    }

    func testEndedReturnsToDryAfterHold() {
        let engine = RainEngine()
        var mem = RainMemory()
        mem.state = .ended
        mem.since = now.addingTimeInterval(-31 * 60)
        let f = engine.evaluate(input([0, 0, 0, 0, 0, 0, 0]), memory: &mem)
        XCTAssertEqual(f.state, .dry)
    }

    func testApproachingHysteresis() {
        let engine = RainEngine()
        var mem = RainMemory()
        _ = engine.evaluate(input([0, 0, 0, 35, 40, 40, 38]), memory: &mem)
        XCTAssertEqual(mem.state, .approaching)
        // 一次沒看到雨區（例如回波抖動）不馬上取消
        var f = engine.evaluate(input([0, 0, 0, 0, 0, 0, 0]), memory: &mem)
        XCTAssertEqual(f.state, .approaching)
        f = engine.evaluate(input([0, 0, 0, 0, 0, 0, 0]), memory: &mem)
        XCTAssertEqual(f.state, .dry)
    }

    func testIntermittentGapIsNotAnEnd() {
        var mem = RainMemory()
        // 中間只空一段：不是雨停
        let f = RainEngine().evaluate(input([40, 40, 0, 0, 40, 40, 40], gauge: 1), memory: &mem)
        XCTAssertNil(f.endWindow)
    }

    func testStaleRadarFallsBackToQPF() throws {
        var mem = RainMemory()
        let inp = RainInputs(now: date("2026-12-10T21:30:00+08:00"), radarTime: t0, reflectivity: [40, 40],
                             qpf1h: 3.2, qpfTime: date("2026-12-10T21:00:00+08:00"))
        let f = RainEngine().evaluate(inp, memory: &mem)
        XCTAssertEqual(f.resolutionMinutes, 60)
        XCTAssertEqual(f.sources, [.cwaQPF1h])
        XCTAssertEqual(f.segments.count, 1)
        XCTAssertEqual(f.segments[0].accumulation, 3.2)
        XCTAssertEqual(f.segments[0].start, date("2026-12-10T21:00:00+08:00"))  // 整小時，不裁切
        XCTAssertNil(f.segments[0].rate)        // 累積量不是雨強
        XCTAssertNil(f.onsetWindow)             // 只有 1 小時累積量：不給開始時間
        XCTAssertEqual(f.state, .approaching)
        XCTAssertEqual(f.confidence, .low)
    }

    func testEverythingStale() {
        var mem = RainMemory()
        let inp = RainInputs(now: t0.addingTimeInterval(3 * 3600), radarTime: t0, reflectivity: [40, 40, 40])
        let f = RainEngine().evaluate(inp, memory: &mem)
        XCTAssertEqual(f.state, .stale)
        XCTAssertTrue(f.segments.isEmpty)
        XCTAssertFalse(f.state.wantsLiveActivity)

        var m2 = RainMemory()
        XCTAssertEqual(RainEngine().evaluate(RainInputs(now: t0), memory: &m2).state, .unknown)
    }

    func testRadarAndGaugeDisagreeLowersConfidence() {
        var mem = RainMemory()
        // 雷達說沒雨，雨量站 10 分鐘有 0.5 mm：算在下雨，但雷達看不到雨區 → 視為減弱、信心低
        let f = RainEngine().evaluate(input([0, 0, 0, 0, 0, 0, 0], gauge: 0.5), memory: &mem)
        XCTAssertEqual(f.state, .easing)
        XCTAssertEqual(f.confidence, .low)
    }

    func testFarOnsetIsLowConfidence() {
        var mem = RainMemory()
        let f = RainEngine().evaluate(input([0, 0, 0, 0, 0, 0, 40]), memory: &mem)
        XCTAssertEqual(f.state, .approaching)
        XCTAssertEqual(f.confidence, .low)
    }

    func testForecastIsCodable() throws {
        var mem = RainMemory()
        let f = RainEngine().evaluate(input([0, 0, 35, 40, 40, 38, 30]), memory: &mem)
        let back = try JSONDecoder().decode(RainForecast.self, from: JSONEncoder().encode(f))
        XCTAssertEqual(back, f)
    }
}
