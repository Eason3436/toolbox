#if DEBUG
import SwiftUI

/// Xcode 預覽用的虛構文件，全部在程式裡畫出來，不含真實資料
@MainActor
private enum SampleDocument {
    static func receipt(length: Double = 1.6) -> UIImage {
        draw(CGSize(width: 320, height: 320 * length), background: .white) { size in
            UIColor.systemRed.setFill()
            UIBezierPath(roundedRect: CGRect(x: 120, y: 24, width: 80, height: 48), cornerRadius: 10).fill()
            text("電子發票證明聯", at: 84, size: 20, in: size)
            text("AB-12345678", at: 116, size: 26, weight: .bold, in: size)
            for (i, y) in stride(from: 176.0, to: Double(size.height) - 70, by: 26).enumerated() {
                line("測試品項 \(i + 1)", "\(30 + i * 7)", y: y, width: size.width)
            }
            line("合計", "520", y: Double(size.height) - 46, width: size.width, weight: .bold)
        }
    }

    static func payment() -> UIImage {
        draw(CGSize(width: 320, height: 560), background: UIColor(white: 0.08, alpha: 1)) { size in
            UIColor.systemGreen.setFill()
            UIBezierPath(ovalIn: CGRect(x: 130, y: 60, width: 60, height: 60)).fill()
            text("付款成功", at: 142, size: 20, color: .white, in: size)
            text("NT$ 185", at: 178, size: 40, weight: .semibold, color: .white, in: size)
            for (i, pair) in [("商店名稱", "示範咖啡"), ("付款方式", "LINE Pay"), ("交易時間", "2026/11/30 09:12")].enumerated() {
                line(pair.0, pair.1, y: 280 + Double(i) * 40, width: size.width, color: .lightGray)
            }
        }
    }

    private static func draw(_ size: CGSize, background: UIColor, _ content: (CGSize) -> Void) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            background.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            content(size)
        }
    }

    private static func attributed(_ s: String, _ size: Double, _ weight: UIFont.Weight, _ color: UIColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    }

    private static func text(_ s: String, at y: Double, size: Double, weight: UIFont.Weight = .regular, color: UIColor = .black, in page: CGSize) {
        let t = attributed(s, size, weight, color)
        t.draw(at: CGPoint(x: (page.width - t.size().width) / 2, y: y))
    }

    private static func line(_ a: String, _ b: String, y: Double, width: Double, weight: UIFont.Weight = .regular, color: UIColor = .black) {
        attributed(a, 15, weight, color).draw(at: CGPoint(x: 24, y: y))
        let right = attributed(b, 15, weight, color)
        right.draw(at: CGPoint(x: width - 24 - right.size().width, y: y))
    }
}

/// 只看掃描效果，一直循環
private struct ScanPreview: View {
    let image: UIImage
    @State private var assets: DocumentScanAssets?
    @State private var clock = ScanClock()

    var body: some View {
        DocumentStageView(image: image, bounds: CGSize(width: 270, height: 380), motion: ScanMotion(), clock: clock, assets: $assets,
                          onReady: { clock.start(at: .now) })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.background)
    }
}

/// 整個面板：假的解析工作在 6 秒後回來或失敗（只有預覽會這樣等）
private struct PanelPreview: View {
    var fails = false
    @State private var model: DocumentProcessingViewModel?
    @State private var assets: DocumentScanAssets?
    @State private var frame: CGRect = .zero

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            if let model {
                DocumentProcessingView(model: model, dismissTitle: "手動輸入", assets: $assets, documentFrame: $frame, onDismiss: {}) {
                    if case .entry(let draft) = model.outcome {
                        ExtractionTransitionView(draft: draft, currency: "TWD", documentFrame: frame) {}
                    }
                }
            }
        }
        .task {
            let model = DocumentProcessingViewModel { _, report in
                report(.scanning)
                try await Task.sleep(for: .seconds(4))
                report(.extracting)
                try await Task.sleep(for: .seconds(2))
                if fails { throw DocumentParser.ParseError.noAmount }
                var draft = EntryDraft(amount: 520, merchant: "示範書店", date: .now)
                draft.regions = [.amount: CGRect(x: 0.82, y: 0.91, width: 0.1, height: 0.035)]
                return .entry(draft)
            }
            self.model = model
            if let data = SampleDocument.receipt().pngData() { model.start(.photo(data)) }
        }
    }
}

#Preview("紙本發票") { ScanPreview(image: SampleDocument.receipt()) }
#Preview("長條發票") { ScanPreview(image: SampleDocument.receipt(length: 4.5)) }
#Preview("付款截圖・深色") { ScanPreview(image: SampleDocument.payment()).preferredColorScheme(.dark) }
#Preview("CSV 帳單") { ScanPreview(image: DocumentThumbnail.placeholder(symbol: "tablecells", label: "CSV")) }
#Preview("JSON 備份・深色") { ScanPreview(image: DocumentThumbnail.placeholder(symbol: "externaldrive", label: "JSON")).preferredColorScheme(.dark) }
#Preview("PDF（還不支援解析）") { ScanPreview(image: DocumentThumbnail.placeholder(symbol: "doc.richtext", label: "PDF")) }
#Preview("整段流程") { PanelPreview() }
#Preview("失敗") { PanelPreview(fails: true) }
#endif
