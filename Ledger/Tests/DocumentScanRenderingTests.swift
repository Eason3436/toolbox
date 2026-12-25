import SwiftUI
import XCTest
@testable import Ledger

/// 真的把掃描畫面畫出來檢查：遮罩有沒有跟著掃描線、兩邊各是什麼
@MainActor
final class DocumentScanRenderingTests: XCTestCase {
    private let size = CGSize(width: 240, height: 400)

    private func fixture(_ name: String) throws -> UIImage {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "png"))
        return try XCTUnwrap(UIImage(contentsOfFile: url.path))
    }

    private func assets(_ name: String, dark: Bool = false, in bounds: CGSize = CGSize(width: 280, height: 380)) async throws -> DocumentScanAssets {
        let image = try fixture(name)
        let accent = dark ? CharacterMatrix.RGB(red: 0.91, green: 0.47, blue: 0.56) : .init(red: 0.37, green: 0.13, blue: 0.24)
        let made = await DocumentScanAssets.make(image: image, documentSize: ScanLayout.fit(image.size, in: bounds),
                                                 appearance: .init(accent: accent, isDark: dark, scale: 3))
        return try XCTUnwrap(made)
    }

    private func render(_ assets: DocumentScanAssets, progress: Double, dark: Bool = false) throws -> UIImage {
        try render(assets, frame: ScanMotion.Frame(progress: progress, drift: 1, beamOpacity: 1, isSettled: false), time: 0, dark: dark)
    }

    private func render(_ assets: DocumentScanAssets, frame: ScanMotion.Frame, time: Double, dark: Bool, scale: Double = 3) throws -> UIImage {
        let view = Canvas { context, _ in
            DocumentScanRenderer(assets: assets, scale: 3).draw(frame, time: time, in: &context)
        }
        .frame(width: assets.layout.canvasSize.width, height: assets.layout.canvasSize.height)
        .background(dark ? Color(red: 0.06, green: 0.06, blue: 0.07) : Color(red: 0.95, green: 0.95, blue: 0.96))
        .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        return try XCTUnwrap(renderer.uiImage)
    }

    private func save(_ image: UIImage, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], let data = image.pngData() else { return }
        try? data.write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }

    /// 一段高度範圍（畫布座標）的像素
    private func pixels(_ image: UIImage, y: ClosedRange<Double>) throws -> [UInt8] {
        let cg = try XCTUnwrap(image.cgImage)
        let crop = try XCTUnwrap(cg.cropping(to: CGRect(x: 0, y: y.lowerBound * 3, width: Double(cg.width), height: (y.upperBound - y.lowerBound) * 3)))
        var data = [UInt8](repeating: 0, count: crop.width * crop.height * 4)
        let context = try XCTUnwrap(CGContext(data: &data, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: crop.width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        return data
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var sum = 0
        for i in a.indices { sum += abs(Int(a[i]) - Int(b[i])) }
        return Double(sum) / Double(a.count)
    }

    func testMaskFollowsTheBeam() async throws {
        let assets = try await assets("receipt")
        let document = try render(assets, progress: 0), matrix = try render(assets, progress: 1)
        for progress in [0.25, 0.5, 0.75] {
            let middle = try render(assets, progress: progress)
            let beam = assets.layout.beamY(progress: progress)
            // 光暈以外：上面跟「全字元」一樣，下面跟「原始文件」一樣
            let above = assets.layout.documentRect.minY + 2 ... beam - 44, below = beam + 34 ... Double(assets.layout.documentRect.maxY) - 2
            XCTAssertLessThan(difference(try pixels(middle, y: above), try pixels(matrix, y: above)), 0.6, "進度 \(progress)")
            XCTAssertLessThan(difference(try pixels(middle, y: below), try pixels(document, y: below)), 0.6, "進度 \(progress)")
            XCTAssertGreaterThan(difference(try pixels(middle, y: above), try pixels(document, y: above)), 4, "進度 \(progress)")
        }
    }

    func testRendersEveryDocumentInBothAppearances() async throws {
        for name in ["receipt", "payment", "long-receipt"] {
            for dark in [false, true] {
                let assets = try await assets(name, dark: dark)
                XCTAssertGreaterThan(assets.cells.cells.count, 300)
                XCTAssertLessThanOrEqual(assets.live.count, 110)
                XCTAssertGreaterThan(assets.live.count, 0)
                for progress in [0.0, 0.5, 1.0] {
                    save(try render(assets, progress: progress, dark: dark), "scan-\(name)-\(dark ? "dark" : "light")-\(Int(progress * 100))")
                }
            }
        }
    }

    /// 照真正的時間軸逐格輸出 60fps：一次完整來回，再收尾。模擬器錄影會掉格，這份用來看動作順不順
    func testExportScanFrames() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        for (name, dark) in [("receipt", false), ("payment", true)] {
            let output = URL(filePath: folder).appending(path: "frames-\(name)")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let assets = try await assets(name, dark: dark)
            var motion = ScanMotion()
            motion.finish(at: 4.2, ending: .document)
            var index = 0
            while true {
                let time = Double(index) / 60
                let frame = motion.frame(at: time)
                try autoreleasepool {
                    let image = try render(assets, frame: frame, time: time, dark: dark, scale: 2)
                    try image.jpegData(compressionQuality: 0.9)?.write(to: output.appending(path: "\(1000 + index).jpg"))
                }
                if frame.isSettled { break }
                index += 1
            }
            XCTAssertGreaterThan(index, 200)
        }
    }

    /// 每一幀只做合成。數字寫進日誌供比較；模擬器不代表實機的 120Hz
    func testMeasurePreparationAndFrameCost() async throws {
        let start = ContinuousClock.now
        let assets = try await assets("receipt")
        let preparation = ContinuousClock.now - start
        let frames = 60
        let drawing = try ContinuousClock().measure {
            for i in 0..<frames { _ = try render(assets, progress: Double(i) / Double(frames)) }
        }
        print("[measure] 準備 \(preparation)，每幀（含 ImageRenderer 輸出）\(drawing / frames)，\(assets.cells.cells.count) 個字元")
        XCTAssertLessThan(preparation, .seconds(3))
    }

    func testRowAssemblyKeepsGlyphsOrderedAndInside() async throws {
        let assets = try await assets("receipt")
        let size = CGSize(width: 390, height: 600)
        let assembly = RowAssembly(matrix: assets.cells, layout: assets.layout, origin: .zero, size: size, rowCount: 12)
        XCTAssertEqual(assembly.rowCount, RowAssembly.maxRows)
        for mover in assembly.movers {
            let end = assembly.position(of: mover, at: assembly.duration)
            XCTAssertEqual(end.x, mover.to.x, accuracy: 0.001)
            XCTAssertEqual(end.y, mover.to.y, accuracy: 0.001)
            XCTAssertTrue(CGRect(origin: .zero, size: size).contains(end))
            XCTAssertEqual(assembly.position(of: mover, at: 0), mover.from)
        }
        XCTAssertEqual(assembly.glyphOpacity(row: 4, at: assembly.duration), 0, accuracy: 0.001)
        XCTAssertEqual(assembly.rowOpacity(row: 4, at: assembly.duration), 1, accuracy: 0.001)
    }
}
