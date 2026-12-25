import Foundation

/// 從 OCR 的文字框找出金額、商家、日期在文件上的位置。
/// 只有文字真的對得上才回傳，不猜。
enum DocumentFieldLocator {
    typealias Observation = ReceiptLayoutParser.Observation

    static func regions(amount: Double, merchant: String, dateText: String, in observations: [Observation]) -> [EntryDraft.Field: CGRect] {
        var regions: [EntryDraft.Field: CGRect] = [:]
        regions[.amount] = amountRegion(amount, in: observations)
        regions[.merchant] = merchantRegion(merchant, in: observations)
        regions[.date] = dateRegion(dateText, in: observations)
        return regions
    }

    private static func amountRegion(_ amount: Double, in observations: [Observation]) -> CGRect? {
        guard amount > 0 else { return nil }
        let totalWords = ["合計", "總計", "總金額", "應付", "實付", "付款金額", "交易金額", "消費金額", "NT$", "$"]
        var best: (rect: CGRect, score: Double)?
        for o in observations {
            // 「總計：1,280」是一段，從冒號後面取數字
            let tokens = ReceiptLayoutParser.tokens(of: o)
            let isTotalLine = observations.contains { abs($0.midY - o.midY) < o.height * 0.6 && containsAny($0.text, totalWords) }
            for token in tokens {
                let tail = token.text.split { ":：$".contains($0) }.last.map(String.init) ?? token.text
                guard let value = StatementValue.amount(tail), abs(abs(value) - amount) < 0.005 else { continue }
                let rect = CGRect(x: token.minX, y: 1 - o.minY - o.height, width: token.maxX - token.minX, height: o.height)
                // 合計那一行最可信；付款截圖沒有「合計」，字最大的就是
                let score = (isTotalLine ? 1 : 0) + o.height * 10
                if score > (best?.score ?? 0) { best = (rect, score) }
            }
        }
        return best.map { clamp($0.rect) }
    }

    private static func merchantRegion(_ merchant: String, in observations: [Observation]) -> CGRect? {
        let name = compact(merchant)
        guard name.count >= 2 else { return nil }
        // 由上往下第一個：店名通常在文件上方
        return observations.sorted { $0.midY > $1.midY }
            .first { compact($0.text).localizedCaseInsensitiveContains(name) }
            .map(rect)
    }

    private static func dateRegion(_ dateText: String, in observations: [Observation]) -> CGRect? {
        guard let day = StatementValue.date(dateText)?.date else { return nil }
        return observations.first { o in
            guard let found = StatementValue.date(o.text)?.date else { return false }
            return Calendar.current.isDate(found, inSameDayAs: day)
        }.map(rect)
    }

    private static func rect(_ o: Observation) -> CGRect {
        clamp(CGRect(x: o.minX, y: 1 - o.minY - o.height, width: o.width, height: o.height))
    }

    private static func clamp(_ rect: CGRect) -> CGRect {
        rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    private static func compact(_ s: String) -> String {
        ReceiptLayoutParser.normalize(s).replacingOccurrences(of: " ", with: "")
    }

    private static func containsAny(_ text: String, _ words: [String]) -> Bool {
        let t = ReceiptLayoutParser.normalize(text)
        return words.contains { t.contains($0) }
    }
}
