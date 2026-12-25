import SwiftUI
import UIKit

/// 掃描動畫用的所有圖，在背景一次畫好；播放時每一幀只做合成，不解碼原圖、也不重畫整張矩陣。
struct DocumentScanAssets: Sendable {
    /// 每隔一段時間換一個字的格子（約 4%），各有各的週期，不會整片一起閃
    struct LiveCell: Sendable {
        var center: CGPoint
        var color: Color
        var opacity: Double
        var firstGlyph: Int
        var period: Double
        var phase: Double

        func glyph(at time: Double) -> Int {
            let step = Int(((time + phase) / period).rounded(.down))
            // 7 跟 16 互質：每次都會換成不同的字
            return (firstGlyph + step * 7) % CharacterMatrix.glyphs.count
        }
    }

    let layout: ScanLayout
    /// 圓角、細邊框、陰影都畫好的原始文件（跟畫布一樣大）
    let card: CGImage
    /// 靜止的字元（跟文件一樣大）
    let matrix: CGImage
    /// 掃描線附近用的：字比較粗、比較亮，帶一點主題色
    let highlight: CGImage
    let beam: CGImage
    let trail: CGImage
    let live: [LiveCell]
    let cells: CharacterMatrix

    /// 畫圖要用到、會隨外觀改變的東西；任何一項不同就要重畫
    struct Appearance: Equatable, Sendable {
        var accent: CharacterMatrix.RGB
        var isDark: Bool
        var scale: Double
    }

    static func make(image: UIImage, documentSize: CGSize, appearance: Appearance) async -> DocumentScanAssets? {
        await Task.detached(priority: .userInitiated) {
            DocumentScanRasterizer(layout: ScanLayout(documentSize: documentSize), appearance: appearance).render(image)
        }.value
    }
}

/// 把縮圖畫成 `DocumentScanAssets`。純 Core Graphics／Core Text，不碰畫面，可以在背景跑。
struct DocumentScanRasterizer {
    let layout: ScanLayout
    let appearance: DocumentScanAssets.Appearance

    func render(_ image: UIImage) -> DocumentScanAssets? {
        guard let cells = sample(image),
              let card = drawCard(image),
              let beam = ScanningBeam.beamImage(width: layout.canvasSize.width, appearance: appearance),
              let trail = ScanningBeam.trailImage(width: layout.canvasSize.width, appearance: appearance) else { return nil }

        var random = SeededRandom(seed: 0x1ED6E4)
        var liveIndices: Set<Int> = []
        var live: [DocumentScanAssets.LiveCell] = []
        for (index, cell) in cells.cells.enumerated() where random.unit() < 0.04 && live.count < 110 {
            let ink = CharacterMatrix.ink(for: cell, dark: appearance.isDark)
            liveIndices.insert(index)
            live.append(.init(center: layout.center(column: cell.column, row: cell.row),
                              color: Color(red: ink.color.red, green: ink.color.green, blue: ink.color.blue),
                              opacity: ink.opacity, firstGlyph: cell.glyph,
                              period: 0.7 + random.unit() * 1.4, phase: random.unit() * 2))
        }
        guard let matrix = drawMatrix(cells, skipping: liveIndices, highlighted: false),
              let highlight = drawMatrix(cells, skipping: [], highlighted: true) else { return nil }
        return DocumentScanAssets(layout: layout, card: card, matrix: matrix, highlight: highlight,
                                  beam: beam, trail: trail, live: live, cells: cells)
    }

    /// 降採樣：直接畫進很小的點陣圖，原圖只解碼這一次
    private func sample(_ image: UIImage) -> CharacterMatrix? {
        let width = layout.columns * CharacterMatrix.oversampling
        let height = layout.rows * CharacterMatrix.oversampling
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            // UIImage.draw 會套用照片方向；UIKit 座標原點在左上，要翻過來
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
            UIGraphicsPopContext()
            return true
        }
        guard drawn else { return nil }
        return CharacterMatrix(pixels: pixels, columns: layout.columns, rows: layout.rows, seed: 0xA11CE)
    }

    private func drawCard(_ image: UIImage) -> CGImage? {
        renderer(layout.canvasSize).image { context in
            let rect = layout.documentRect
            let path = UIBezierPath(roundedRect: rect, cornerRadius: layout.cornerRadius)
            let cg = context.cgContext
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: 6), blur: 18,
                         color: UIColor.black.withAlphaComponent(appearance.isDark ? 0.45 : 0.14).cgColor)
            (appearance.isDark ? UIColor(white: 0.16, alpha: 1) : .white).setFill()
            path.fill()
            cg.restoreGState()
            cg.saveGState()
            path.addClip()
            image.draw(in: rect)
            cg.restoreGState()
            (appearance.isDark ? UIColor.white : .black).withAlphaComponent(0.10).setStroke()
            path.lineWidth = 0.5
            path.stroke()
        }.cgImage
    }

    private func drawMatrix(_ cells: CharacterMatrix, skipping: Set<Int>, highlighted: Bool) -> CGImage? {
        let regular = Self.font(size: layout.fontSize, weight: highlighted ? .semibold : .regular)
        let bold = Self.font(size: layout.fontSize, weight: highlighted ? .bold : .semibold)
        let size = layout.documentSize
        return renderer(size).image { context in
            let cg = context.cgContext
            // 圓角外面不放字，矩陣的輪廓才跟文件一樣
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: layout.cornerRadius).addClip()
            cg.textMatrix = .identity
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
            for (index, cell) in cells.cells.enumerated() where !skipping.contains(index) {
                var (color, opacity) = CharacterMatrix.ink(for: cell, dark: appearance.isDark)
                if highlighted {
                    color = color.mixed(with: appearance.accent, by: 0.6)
                    opacity = min(opacity * 1.5 + 0.15, 1)
                }
                let set = cell.strength > 0.45 ? bold : regular
                cg.setFillColor(red: color.red, green: color.green, blue: color.blue, alpha: opacity)
                let center = layout.center(column: cell.column, row: cell.row)
                var glyph = set.glyphs[cell.glyph]
                var origin = CGPoint(x: center.x - set.advance / 2, y: size.height - center.y - set.capHeight / 2)
                CTFontDrawGlyphs(set.font, &glyph, &origin, 1, cg)
            }
        }.cgImage
    }

    private func renderer(_ size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = appearance.scale
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    private struct GlyphSet {
        var font: CTFont
        var glyphs: [CGGlyph]
        var advance: Double
        var capHeight: Double
    }

    /// 系統等寬字（SF Mono）；16 個字形只查一次
    private static func font(size: Double, weight: UIFont.Weight) -> GlyphSet {
        let font = UIFont.monospacedSystemFont(ofSize: size, weight: weight) as CTFont
        var characters = Array(String(CharacterMatrix.glyphs).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyphs, &advance, 1)
        return GlyphSet(font: font, glyphs: glyphs, advance: advance.width, capHeight: CTFontGetCapHeight(font))
    }
}
