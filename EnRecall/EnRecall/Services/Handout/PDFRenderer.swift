import UIKit
import WebKit

/// HTML → PDF（WebKit 排版、自動分頁），每頁底下畫頁尾：左邊範圍與份量、右邊「1 / 7」。
/// 紙張是 A4，或對折小書的 A5（再交給 BookletImposer 兩頁並排到 A4 橫）
@MainActor
final class PDFRenderer: NSObject, WKNavigationDelegate {
    enum RenderError: LocalizedError {
        case loadFailed

        var errorDescription: String? { "PDF 做不出來，再試一次" }
    }

    private var webView: WKWebView?
    private var continuation: CheckedContinuation<Void, Error>?

    /// A4：595.2 × 841.8 pt
    static let paper = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
    /// A5：A4 的一半（420.9 × 595.2 pt）
    static let a5 = CGRect(x: 0, y: 0, width: 420.9, height: 595.2)

    static func render(html: String, footer: String, paper: CGRect = PDFRenderer.paper) async throws -> Data {
        let renderer = PDFRenderer()
        return try await renderer.make(html: html, footer: footer, paper: paper)
    }

    private func make(html: String, footer: String, paper: CGRect) async throws -> Data {
        let configuration = WKWebViewConfiguration()
        configuration.suppressesIncrementalRendering = true
        let webView = WKWebView(frame: CGRect(origin: .zero, size: paper.size), configuration: configuration)
        webView.navigationDelegate = self
        self.webView = webView
        defer { self.webView = nil }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            webView.loadHTMLString(html, baseURL: nil)
        }

        let pageRenderer = HandoutPageRenderer(footer: footer, paper: paper)
        pageRenderer.addPrintFormatter(webView.viewPrintFormatter(), startingAtPageAt: 0)
        let pages = pageRenderer.numberOfPages
        guard pages > 0 else { throw RenderError.loadFailed }

        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, [kCGPDFContextCreator as String: "EnRecall"])
        pageRenderer.prepare(forDrawingPages: NSRange(location: 0, length: pages))
        for page in 0..<pages {
            UIGraphicsBeginPDFPage()
            pageRenderer.drawPage(at: page, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        return data as Data
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        continuation?.resume()
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: RenderError.loadFailed)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: RenderError.loadFailed)
        continuation = nil
    }
}

/// 紙張大小、邊界、頁尾
private final class HandoutPageRenderer: UIPrintPageRenderer {
    private let footer: String
    private let paper: CGRect
    /// A4：左右 28pt（約 10mm）、上 23pt（約 8mm）、下 16pt，再往上 24pt 是頁尾。A5 收窄一點
    private let insets: UIEdgeInsets

    init(footer: String, paper: CGRect) {
        self.footer = footer
        self.paper = paper
        let isSmall = paper.width < PDFRenderer.paper.width
        insets = isSmall ? UIEdgeInsets(top: 18, left: 20, bottom: 10, right: 20)
                         : UIEdgeInsets(top: 23, left: 28, bottom: 16, right: 28)
        super.init()
        footerHeight = isSmall ? 20 : 24
    }

    override var paperRect: CGRect { paper }

    override var printableRect: CGRect { paper.inset(by: insets) }

    override func drawFooterForPage(at pageIndex: Int, in footerRect: CGRect) {
        let gray = UIColor(white: 0.4, alpha: 1)
        let font = UIFont.monospacedSystemFont(ofSize: 6.5, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: gray]
        let left = paper.minX + insets.left
        let right = paper.maxX - insets.right
        let lineY = footerRect.minY + 6

        if let context = UIGraphicsGetCurrentContext() {
            context.setStrokeColor(UIColor(white: 0.85, alpha: 1).cgColor)
            context.setLineWidth(0.75)
            context.move(to: CGPoint(x: left, y: lineY))
            context.addLine(to: CGPoint(x: right, y: lineY))
            context.strokePath()
        }
        let textY = lineY + 4
        (footer as NSString).draw(at: CGPoint(x: left, y: textY), withAttributes: attributes)
        let page = "\(pageIndex + 1) / \(numberOfPages)" as NSString
        let width = page.size(withAttributes: attributes).width
        page.draw(at: CGPoint(x: right - width, y: textY), withAttributes: attributes)
    }
}

/// 對折小書：A5 的頁兩頁並排到 A4 橫的正反面（騎馬釘頁序）。
/// 雙面列印、短邊翻頁，整疊一起對折，就是 1、2、3… 順著翻的小書；頁數不是 4 的倍數時後面補空白頁
enum BookletImposer {
    /// 一面紙上左右兩頁（從 0 起算；nil＝空白頁）。順序：第 1 張正面、第 1 張反面、第 2 張正面…
    struct Side: Equatable {
        let leading: Int?
        let trailing: Int?
    }

    static func sides(pageCount: Int) -> [Side] {
        guard pageCount > 0 else { return [] }
        let total = (pageCount + 3) / 4 * 4
        func page(_ index: Int) -> Int? { index < pageCount ? index : nil }
        var result: [Side] = []
        for sheet in 0..<(total / 4) {
            let outer = 2 * sheet
            result.append(Side(leading: page(total - 1 - outer), trailing: page(outer)))
            result.append(Side(leading: page(outer + 1), trailing: page(total - 2 - outer)))
        }
        return result
    }

    /// A5 的 PDF → A4 橫、可以對折的 PDF
    @MainActor
    static func impose(_ data: Data) throws -> Data {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider), document.numberOfPages > 0 else {
            throw PDFRenderer.RenderError.loadFailed
        }
        let sheet = CGRect(x: 0, y: 0, width: PDFRenderer.paper.height, height: PDFRenderer.paper.width)
        let half = sheet.width / 2
        let output = NSMutableData()
        UIGraphicsBeginPDFContextToData(output, sheet, [kCGPDFContextCreator as String: "EnRecall"])
        for side in sides(pageCount: document.numberOfPages) {
            UIGraphicsBeginPDFPage()
            guard let context = UIGraphicsGetCurrentContext() else { continue }
            for (slot, x) in [(side.leading, 0.0), (side.trailing, half)] {
                // CGPDFDocument 的頁從 1 起算
                guard let number = slot, let page = document.page(at: number + 1) else { continue }
                let box = page.getBoxRect(.mediaBox)
                let target = CGRect(x: x, y: 0, width: half, height: sheet.height)
                let scale = min(target.width / box.width, target.height / box.height)
                context.saveGState()
                // UIKit 的座標原點在左上，PDF 在左下：翻過來再畫
                context.translateBy(x: target.minX + (target.width - box.width * scale) / 2,
                                    y: target.maxY - (target.height - box.height * scale) / 2)
                context.scaleBy(x: scale, y: -scale)
                context.translateBy(x: -box.minX, y: -box.minY)
                context.drawPDFPage(page)
                context.restoreGState()
            }
            // 對折線：上下各一小段，印在中間
            context.setStrokeColor(UIColor(white: 0.8, alpha: 1).cgColor)
            context.setLineWidth(0.5)
            for (from, to) in [(0.0, 8.0), (sheet.height - 8, sheet.height)] {
                context.move(to: CGPoint(x: half, y: from))
                context.addLine(to: CGPoint(x: half, y: to))
            }
            context.strokePath()
        }
        UIGraphicsEndPDFContext()
        return output as Data
    }
}
