import XCTest
@testable import Ledger

final class ScanMotionTests: XCTestCase {
    private let pass = ScanMotion.passDuration

    func testLoopGoesDownThenUp() {
        let m = ScanMotion()
        XCTAssertEqual(m.frame(at: 0).progress, 0, accuracy: 0.001)
        XCTAssertEqual(m.frame(at: pass / 2).progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(m.frame(at: pass).progress, 1, accuracy: 0.001)
        XCTAssertEqual(m.frame(at: pass * 1.5).progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(m.frame(at: pass * 2).progress, 0, accuracy: 0.001)
        XCTAssertGreaterThan(m.frame(at: pass * 0.5).drift, 0.9)
        XCTAssertLessThan(m.frame(at: pass * 1.5).drift, -0.9)
        XCTAssertFalse(m.frame(at: 100).isSettled)
    }

    func testFirstPassCompletesBeforeEnding() {
        var m = ScanMotion()
        m.finish(at: 0.1, ending: .document)
        XCTAssertEqual(m.frame(at: pass / 2).progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(m.frame(at: pass).progress, 1, accuracy: 0.001)
        let end = m.frame(at: pass + 2)
        XCTAssertTrue(end.isSettled)
        XCTAssertEqual(end.progress, 0, accuracy: 0.001)
        XCTAssertEqual(end.beamOpacity, 0, accuracy: 0.001)
    }

    /// 不管在哪一刻結束，畫面都不能跳：相鄰兩幀（120Hz）的位移不超過正常最快速度的 1.6 倍
    func testEndingNeverJumps() {
        let frame = 1.0 / 120
        let limit = Double.pi / 2 / pass * frame * 1.6
        for ending in [ScanMotion.Ending.document, .matrix] {
            for immediately in [false, true] {
                for step in 0..<70 {
                    var m = ScanMotion()
                    m.finish(at: Double(step) * 0.1, ending: ending, immediately: immediately)
                    var last = m.frame(at: 0).progress
                    var t = 0.0
                    while t < 12 {
                        t += frame
                        let now = m.frame(at: t).progress
                        XCTAssertLessThan(abs(now - last), limit, "結束於 \(Double(step) * 0.1) 秒、\(t) 秒時跳動")
                        last = now
                    }
                    XCTAssertEqual(last, ending.target, accuracy: 0.001)
                }
            }
        }
    }

    func testFinishOnlyCountsOnce() {
        var m = ScanMotion()
        m.finish(at: 2, ending: .document)
        let first = m
        m.finish(at: 3, ending: .matrix)
        XCTAssertEqual(m, first)
    }

    func testClockStopsInBackground() {
        let start = Date(timeIntervalSince1970: 1_000)
        var clock = ScanClock()
        clock.start(at: start)
        clock.pause(at: start + 2)
        XCTAssertEqual(clock.elapsed(at: start + 60), 2, accuracy: 0.001)
        clock.resume(at: start + 60)
        XCTAssertEqual(clock.elapsed(at: start + 61), 3, accuracy: 0.001)
    }

    func testLayoutKeepsAspectRatioAndCoversDocument() {
        let strip = ScanLayout.fit(CGSize(width: 400, height: 2400), in: CGSize(width: 260, height: 360))
        XCTAssertEqual(strip, CGSize(width: 60, height: 360))
        let layout = ScanLayout(documentSize: CGSize(width: 240, height: 340))
        XCTAssertTrue((4...6).contains(layout.fontSize))
        // 進度 0：柔和範圍整段在文件上方；1：整段在文件下方
        XCTAssertLessThanOrEqual(layout.beamY(progress: 0) + ScanLayout.feather / 2, Double(layout.documentRect.minY) + 0.001)
        XCTAssertGreaterThanOrEqual(layout.beamY(progress: 1) - ScanLayout.feather / 2, Double(layout.documentRect.maxY) - 0.001)
    }
}
