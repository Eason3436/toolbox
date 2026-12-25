import SwiftUI
import UIKit

/// 文件縮圖：照片縮小到畫面需要的大小；CSV 畫出真正的前幾列；其他檔案畫一張有檔案圖示的紙。
/// 不用 Quick Look：系統服務沒回應時會一直等，匯入會跟著卡住。
enum DocumentThumbnail {
    /// 動畫和表單附件都用這張，不留原圖
    static let maxPixelSize = 1200.0
    private static let paper = CGSize(width: 240, height: 312)

    static func load(_ source: DocumentSource) async -> UIImage {
        switch source.content {
        case .image(let data):
            return await downsample(data) ?? placeholder(symbol: source.kind.symbol, label: "")
        case .file(let url):
            if source.kind == .photo, let data = try? Data(contentsOf: url), let image = await downsample(data) { return image }
            if source.kind == .csv, let image = await table(url) { return image }
            return placeholder(symbol: source.kind.symbol, label: url.pathExtension.uppercased())
        }
    }

    /// 把 CSV 的前 20 列畫成表格
    private static func table(_ url: URL) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url), let text = DocumentParser.decodeText(data) else { return nil }
            let rows = CSVTable.rows(from: String(text.prefix(6000))).prefix(20)
            guard let columns = rows.map(\.count).max(), columns > 0 else { return nil }
            let shown = min(columns, 5)
            let width = (paper.width - 28) / Double(shown)
            return UIGraphicsImageRenderer(size: paper, format: format()).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: paper))
                tint().withAlphaComponent(0.85).setFill()
                context.fill(CGRect(x: 0, y: 0, width: paper.width, height: 7))
                for (index, row) in rows.enumerated() {
                    let y = 20 + Double(index) * 14
                    for (column, cell) in row.prefix(shown).enumerated() {
                        let isAmount = StatementValue.amount(cell) != nil
                        let text = NSAttributedString(string: String(cell.prefix(12)), attributes: [
                            .font: UIFont.systemFont(ofSize: 8.5, weight: isAmount ? .semibold : .regular),
                            .foregroundColor: isAmount ? tint() : UIColor(white: 0.18, alpha: 1),
                        ])
                        text.draw(in: CGRect(x: 14 + Double(column) * width, y: y, width: width - 4, height: 12))
                    }
                    UIColor(white: 0.88, alpha: 1).setFill()
                    context.fill(CGRect(x: 14, y: y + 12.5, width: paper.width - 28, height: 0.4))
                }
            }
        }.value
    }

    private static func format() -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return format
    }

    /// 紙是白的，一律用淺色模式的主題色
    private static func tint() -> UIColor {
        UIColor(Theme.color(for: UserDefaults.standard.string(forKey: Theme.key) ?? "rose"))
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
    }

    /// 用 ImageIO 直接解出小圖：1200 萬像素的照片不用整張攤開在記憶體裡，方向也一起轉好
    private static func downsample(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
        }.value
    }

    static func placeholder(symbol: String, label: String) -> UIImage {
        let size = paper
        return UIGraphicsImageRenderer(size: size, format: format()).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let tint = tint()
            let config = UIImage.SymbolConfiguration(pointSize: 84, weight: .medium)
            if let icon = UIImage(systemName: symbol, withConfiguration: config)?.withTintColor(tint, renderingMode: .alwaysOriginal) {
                icon.draw(at: CGPoint(x: (size.width - icon.size.width) / 2, y: (size.height - icon.size.height) / 2 - 14))
            }
            let text = NSAttributedString(string: label, attributes: [
                .font: UIFont.monospacedSystemFont(ofSize: 24, weight: .semibold),
                .foregroundColor: tint.withAlphaComponent(0.75),
            ])
            text.draw(at: CGPoint(x: (size.width - text.size().width) / 2, y: size.height - 74))
        }
    }
}
