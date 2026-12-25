import SwiftUI

/// 把一幀畫到 Canvas：文件、字元、掃描線全部用同一個 `frame.progress`
struct DocumentScanRenderer {
    let assets: DocumentScanAssets
    let scale: Double

    func draw(_ frame: ScanMotion.Frame, time: Double, in context: inout GraphicsContext) {
        let layout = assets.layout
        let rect = layout.documentRect
        let canvas = CGRect(origin: .zero, size: layout.canvasSize)
        let beamY = layout.beamY(progress: frame.progress)
        let half = ScanLayout.feather / 2

        // 掃描線下方：原始文件
        if frame.progress < 1 {
            context.drawLayer { layer in
                layer.draw(image(assets.card), in: canvas)
                mask(&layer, canvas, from: beamY - half, to: beamY + half, colors: [.clear, .white])
            }
        }
        // 掃描線上方：字元矩陣
        if frame.progress > 0 {
            context.drawLayer { layer in
                layer.draw(image(assets.matrix), in: rect)
                drawLiveCells(at: time, above: beamY + half, in: &layer)
                mask(&layer, canvas, from: beamY - half, to: beamY + half, colors: [.white, .clear])
            }
        }
        guard frame.beamOpacity > 0.001 else { return }
        // 靠近掃描線的字比較粗、比較亮
        if frame.progress > 0 {
            context.drawLayer { layer in
                layer.opacity = frame.beamOpacity
                layer.draw(image(assets.highlight), in: rect)
                mask(&layer, canvas, from: beamY - 34, to: beamY + half,
                     stops: [.init(color: .clear, location: 0), .init(color: .white, location: 34 / (34 + half)), .init(color: .clear, location: 1)])
            }
        }
        drawBeam(frame, y: beamY, in: context)
    }

    private func drawLiveCells(at time: Double, above limit: Double, in layer: inout GraphicsContext) {
        let origin = assets.layout.documentRect.origin
        let font = Font.system(size: assets.layout.fontSize, weight: .medium, design: .monospaced)
        // 16 個字形每幀只排版一次，每格再換顏色
        let glyphs = CharacterMatrix.glyphs.map { layer.resolve(Text(String($0)).font(font)) }
        for cell in assets.live where origin.y + cell.center.y < limit {
            var glyph = glyphs[cell.glyph(at: time)]
            glyph.shading = .color(cell.color.opacity(cell.opacity))
            layer.draw(glyph, at: CGPoint(x: origin.x + cell.center.x, y: origin.y + cell.center.y))
        }
    }

    private func drawBeam(_ frame: ScanMotion.Frame, y: Double, in context: GraphicsContext) {
        let width = assets.layout.canvasSize.width
        var glow = context
        // 光暈拖在行進方向的後面；轉彎時速度變慢，兩邊都淡掉
        glow.opacity = frame.beamOpacity * abs(frame.drift)
        if frame.drift > 0 {
            glow.draw(image(assets.trail), in: CGRect(x: 0, y: y - ScanningBeam.trailHeight, width: width, height: ScanningBeam.trailHeight))
        } else {
            glow.translateBy(x: 0, y: y)
            glow.scaleBy(x: 1, y: -1)
            glow.draw(image(assets.trail), in: CGRect(x: 0, y: -ScanningBeam.trailHeight, width: width, height: ScanningBeam.trailHeight))
        }
        var line = context
        line.opacity = frame.beamOpacity
        line.draw(image(assets.beam), in: CGRect(x: 0, y: y - ScanningBeam.height / 2, width: width, height: ScanningBeam.height))
    }

    private func image(_ cgImage: CGImage) -> Image { Image(decorative: cgImage, scale: scale) }

    private func mask(_ layer: inout GraphicsContext, _ canvas: CGRect, from: Double, to: Double, colors: [Color]) {
        mask(&layer, canvas, from: from, to: to,
             stops: [.init(color: colors[0], location: 0), .init(color: colors[1], location: 1)])
    }

    /// 只留下漸層遮罩不透明的部分
    private func mask(_ layer: inout GraphicsContext, _ canvas: CGRect, from: Double, to: Double, stops: [Gradient.Stop]) {
        layer.blendMode = .destinationIn
        layer.fill(Path(canvas), with: .linearGradient(Gradient(stops: stops),
                                                       startPoint: CGPoint(x: 0, y: from), endPoint: CGPoint(x: 0, y: to)))
    }
}
