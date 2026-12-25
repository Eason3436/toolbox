import Foundation

/// 批次匯入的完成動畫：矩陣裡的字元依序滑到交易列的位置。
/// 起點、終點先算好，播放時只做內插。只用 Foundation，可以單元測試。
struct RowAssembly: Equatable, Sendable {
    struct Mover: Equatable, Sendable {
        var glyph: Int
        var from: CGPoint
        var to: CGPoint
        var row: Int
        /// 開始移動的時間（秒）
        var delay: Double
    }

    static let maxRows = 5
    static let rowHeight = 52.0
    private static let travel = 0.55
    /// 每列前段排標題、後段排金額
    private static let titleGlyphs = 12
    private static let amountGlyphs = 6

    let movers: [Mover]
    let rowCount: Int
    var duration: Double { (movers.map(\.delay).max() ?? 0) + Self.travel + 0.3 }

    /// - Parameters:
    ///   - origin: 文件左上角在畫布裡的位置
    ///   - size: 畫布大小；交易列用整個寬度、垂直置中
    init(matrix: CharacterMatrix, layout: ScanLayout, origin: CGPoint, size: CGSize, rowCount: Int) {
        let rows = min(max(rowCount, 0), Self.maxRows)
        self.rowCount = rows
        let perRow = Self.titleGlyphs + Self.amountGlyphs
        // 挑最濃的格子（看得到的字），再照原本的上下左右排好，移動時才不會互相交叉
        let picked = matrix.cells.enumerated()
            .sorted { ($0.element.strength, $1.offset) > ($1.element.strength, $0.offset) }
            .prefix(rows * perRow)
            .map(\.element)
            .sorted { ($0.row, $0.column) < ($1.row, $1.column) }
        let pitch = layout.fontSize * 1.05
        let top = (Double(size.height) - Double(rows) * Self.rowHeight) / 2
        movers = picked.enumerated().map { index, cell in
            let row = index / perRow, slot = index % perRow
            let center = layout.center(column: cell.column, row: cell.row)
            let x = slot < Self.titleGlyphs
                ? (Double(slot) + 0.5) * pitch
                : Double(size.width) - (Double(perRow - slot) - 0.5) * pitch
            return Mover(glyph: cell.glyph,
                         from: CGPoint(x: origin.x + center.x, y: origin.y + center.y),
                         to: CGPoint(x: x, y: top + (Double(row) + 0.5) * Self.rowHeight),
                         row: row, delay: Double(row) * 0.07 + Double(slot) * 0.006)
        }
    }

    func position(of mover: Mover, at time: Double) -> CGPoint {
        let u = ScanMotion.smoothstep((time - mover.delay) / Self.travel)
        return CGPoint(x: mover.from.x + (mover.to.x - mover.from.x) * u, y: mover.from.y + (mover.to.y - mover.from.y) * u)
    }

    /// 字元到位後淡出，換成那一列真正的文字
    func glyphOpacity(row: Int, at time: Double) -> Double { 1 - rowOpacity(row: row, at: time) }

    func rowOpacity(row: Int, at time: Double) -> Double {
        ScanMotion.smoothstep((time - Double(row) * 0.07 - Self.travel + 0.05) / 0.3)
    }

    /// 沒被選中的字元一開始就慢慢退掉
    func matrixOpacity(at time: Double) -> Double { 1 - ScanMotion.smoothstep(time / 0.4) }
}
