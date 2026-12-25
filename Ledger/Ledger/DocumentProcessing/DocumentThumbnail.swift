import QuickLookThumbnailing
import SwiftUI
import UIKit

/// 文件縮圖：照片縮小到畫面需要的大小；檔案用系統的 Quick Look，做不出來就畫一張有檔案圖示的紙
enum DocumentThumbnail {
    /// 動畫和表單附件都用這張，不留原圖
    static let maxPixelSize = 1200.0

    static func load(_ source: DocumentSource, scale: Double) async -> UIImage {
        switch source.content {
        case .image(let data):
            return await downsample(data) ?? placeholder(symbol: source.kind.symbol, label: "")
        case .file(let url):
            if source.kind == .photo, let data = try? Data(contentsOf: url), let image = await downsample(data) { return image }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 260, height: 340), scale: scale,
                                                       representationTypes: .thumbnail)
            if let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { return result.uiImage }
            return placeholder(symbol: source.kind.symbol, label: url.pathExtension.uppercased())
        }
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
        let size = CGSize(width: 240, height: 312)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let tint = UIColor(Theme.color(for: UserDefaults.standard.string(forKey: Theme.key) ?? "rose"))
                .resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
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
