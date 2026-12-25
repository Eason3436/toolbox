import XCTest
@testable import Ledger

final class CharacterMatrixTests: XCTestCase {
    /// 白底，中間一塊指定顏色；`transparentEdge` 時最左欄透明
    private func pixels(columns: Int, rows: Int, paper: [UInt8] = [255, 255, 255, 255], block: [UInt8],
                        transparentEdge: Bool = false) -> [UInt8] {
        let k = CharacterMatrix.oversampling
        var out: [UInt8] = []
        for y in 0..<(rows * k) {
            for x in 0..<(columns * k) {
                let column = x / k, row = y / k
                if transparentEdge, column == 0 { out += [0, 0, 0, 0]; continue }
                let inside = (columns / 3..<columns * 2 / 3).contains(column) && (rows / 3..<rows * 2 / 3).contains(row)
                out += inside ? block : paper
            }
        }
        return out
    }

    func testKeepsColorAndOutline() throws {
        let m = CharacterMatrix(pixels: pixels(columns: 9, rows: 9, block: [220, 30, 30, 255]), columns: 9, rows: 9, seed: 7)
        XCTAssertEqual(m.cells.count, 81)
        let center = try XCTUnwrap(m.cells.first { $0.column == 4 && $0.row == 4 })
        let corner = try XCTUnwrap(m.cells.first { $0.column == 0 && $0.row == 0 })
        XCTAssertGreaterThan(center.color.red, 0.8)
        XCTAssertLessThan(center.color.green, 0.2)
        XCTAssertGreaterThan(center.strength, corner.strength + 0.5)
        for dark in [false, true] {
            XCTAssertGreaterThan(CharacterMatrix.ink(for: center, dark: dark).opacity,
                                 CharacterMatrix.ink(for: corner, dark: dark).opacity * 2)
            let ink = CharacterMatrix.ink(for: center, dark: dark).color
            XCTAssertGreaterThan(ink.red, ink.green, "彩色區域要保留色相")
        }
    }

    func testBlackTextStaysVisibleInDarkMode() throws {
        let m = CharacterMatrix(pixels: pixels(columns: 6, rows: 6, block: [0, 0, 0, 255]), columns: 6, rows: 6, seed: 7)
        let center = try XCTUnwrap(m.cells.first { $0.column == 3 && $0.row == 3 })
        XCTAssertGreaterThan(CharacterMatrix.ink(for: center, dark: true).color.luminance, 0.8)
        XCTAssertLessThan(CharacterMatrix.ink(for: center, dark: false).color.luminance, 0.3)
    }

    /// 深色模式的付款截圖：底是黑的，白字才是內容
    func testDarkScreenshotTreatsWhiteTextAsInk() throws {
        let m = CharacterMatrix(pixels: pixels(columns: 6, rows: 6, paper: [16, 16, 18, 255], block: [245, 245, 245, 255]),
                                columns: 6, rows: 6, seed: 7)
        let center = try XCTUnwrap(m.cells.first { $0.column == 3 && $0.row == 3 })
        let corner = try XCTUnwrap(m.cells.first { $0.column == 0 && $0.row == 0 })
        XCTAssertGreaterThan(center.strength, corner.strength + 0.5)
    }

    func testSkipsTransparentCellsAndIsStable() {
        let data = pixels(columns: 6, rows: 6, block: [0, 0, 0, 255], transparentEdge: true)
        let a = CharacterMatrix(pixels: data, columns: 6, rows: 6, seed: 3)
        XCTAssertEqual(a.cells.count, 30)
        XCTAssertEqual(a, CharacterMatrix(pixels: data, columns: 6, rows: 6, seed: 3))
        XCTAssertTrue(CharacterMatrix(pixels: [], columns: 6, rows: 6, seed: 3).cells.isEmpty)
    }
}
