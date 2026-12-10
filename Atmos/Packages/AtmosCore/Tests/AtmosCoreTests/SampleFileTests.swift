import Foundation
import XCTest
@testable import AtmosCore

/// 用完整下載的 CWA 檔案驗證 Range 讀取（檔案太大不放 repo）。
/// `ATMOS_SAMPLE_DIR=/path swift test`，資料夾裡放 F-B0046-001.json、O-A0059-001.json；沒設就跳過。
final class SampleFileTests: XCTestCase {
    func url(_ name: String) throws -> URL {
        guard let dir = ProcessInfo.processInfo.environment["ATMOS_SAMPLE_DIR"] else {
            throw XCTSkip("ATMOS_SAMPLE_DIR 沒設")
        }
        let u = URL(fileURLWithPath: dir).appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: u.path) else { throw XCTSkip("\(name) 不在 \(dir)") }
        return u
    }

    func check(_ name: String, product: GridProduct, at here: Coordinate) async throws {
        let data = try Data(contentsOf: url(name))
        // 完整解析當標準答案
        let root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let content = ((((root["cwaopendata"] as! [String: Any])["dataset"] as! [String: Any])["contents"]
            as! [String: Any])["content"] as! String)
        let all = content.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces))! }
        XCTAssertEqual(all.count, product.spec.count)

        let cell = try XCTUnwrap(product.spec.cell(containing: here))
        let window = product.spec.window(around: cell, radius: 40)
        let source = MemorySource(data)
        let slice = try await GridReader(source: source, product: product).read(window)
        for y in window.y0...window.y1 {
            for x in window.x0...window.x1 {
                XCTAssertEqual(slice[x, y], product.interpret(all[y * product.spec.nx + x]), "\(name) \(x),\(y)")
            }
        }
        let read = source.requests.reduce(0) { $0 + $1.count }
        print("\(name): 讀了 \(read) bytes／整檔 \(data.count) bytes（\(source.requests.count) 次請求）")
    }

    func testQPFRangeReadMatchesFullFile() async throws {
        try await check("F-B0046-001.json", product: .rainfallForecast1h,
                        at: Coordinate(latitude: 25.1333, longitude: 121.7405))  // 基隆
    }

    func testRadarRangeReadMatchesFullFile() async throws {
        try await check("O-A0059-001.json", product: .radarReflectivity,
                        at: Coordinate(latitude: 25.0339, longitude: 121.5645))  // 台北 101
    }
}
