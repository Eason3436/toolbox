import Foundation

/// 掃描畫面的尺寸：文件多大、字元多大、格子怎麼排
struct ScanLayout: Equatable, Sendable {
    /// 掃描線是文件寬度的幾倍
    static let beamWidthRatio = 1.32
    /// 原始文件和字元矩陣交接的柔和範圍
    static let feather = 14.0
    /// 畫布比文件多出來的上下空間（陰影、光暈）
    static let verticalBleed = 44.0

    let documentSize: CGSize
    let fontSize: Double
    let columns: Int
    let rows: Int

    init(documentSize: CGSize) {
        self.documentSize = documentSize
        fontSize = min(max(Double(documentSize.width) / 44, 4), 6)
        columns = max(Int(Double(documentSize.width) / (fontSize * 0.88)), 1)
        rows = max(Int(Double(documentSize.height) / (fontSize * 1.24)), 1)
    }

    var cornerRadius: Double { min(16, Double(documentSize.width) * 0.075) }

    var canvasSize: CGSize {
        CGSize(width: documentSize.width * Self.beamWidthRatio, height: documentSize.height + Self.verticalBleed * 2)
    }

    /// 文件在畫布裡的位置
    var documentRect: CGRect {
        CGRect(x: (canvasSize.width - documentSize.width) / 2, y: Self.verticalBleed,
               width: documentSize.width, height: documentSize.height)
    }

    /// 格子中心，原點在文件左上角
    func center(column: Int, row: Int) -> CGPoint {
        CGPoint(x: (Double(column) + 0.5) * Double(documentSize.width) / Double(columns),
                y: (Double(row) + 0.5) * Double(documentSize.height) / Double(rows))
    }

    /// 掃描線在畫布裡的高度。起點、終點各超出文件半個柔和範圍，
    /// 所以進度 0 時整份都是原始文件、1 時整份都是字元
    func beamY(progress: Double) -> Double {
        Double(documentRect.minY) - Self.feather / 2 + progress * (Double(documentSize.height) + Self.feather)
    }

    /// 等比例縮進 `bounds`；長條發票只會變窄，不會被壓扁
    static func fit(_ image: CGSize, in bounds: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = min(bounds.width / image.width, bounds.height / image.height)
        return CGSize(width: (image.width * scale).rounded(), height: (image.height * scale).rounded())
    }
}
