import Foundation

/// 帳單上各種寫法的日期與金額
enum StatementValue {
    struct ParsedDate: Equatable {
        var date: Date
        var hasTime: Bool
    }

    /// 「2026/11/6 11:02:00」「115/11/06 11:02」「2026-11-06」「2026年11月6日」「20261106」「1151106」。
    /// 年份小於 1911 當民國年；沒寫年份的不猜，回傳 nil
    static func date(_ text: String, calendar: Calendar = .current) -> ParsedDate? {
        let t = ReceiptLayoutParser.normalize(text).trimmingCharacters(in: .whitespaces)
        let time = #"(?:\D{0,3}?(\d{1,2}):(\d{2})(?::(\d{2}))?)?"#
        let separated = #"(?<!\d)(\d{2,4})\s*[/\-.年]\s*(\d{1,2})\s*[/\-.月]\s*(\d{1,2})日?"# + time
        let compact = #"^(\d{3,4})(\d{2})(\d{2})(?!\d)"# + time
        guard let g = groups(separated, in: t) ?? groups(compact, in: t),
              var year = g[0], let month = g[1], let day = g[2],
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        if year < 1911 { year += 1911 }
        let hasTime = g[3] != nil
        var parts = DateComponents(year: year, month: month, day: day)
        parts.hour = g[3] ?? 12
        parts.minute = g[4] ?? 0
        parts.second = g[5] ?? 0
        guard (parts.hour ?? 0) < 24, let date = calendar.date(from: parts),
              // 2/30 這種日期會被月曆往後推，不接受
              calendar.component(.day, from: date) == day else { return nil }
        return ParsedDate(date: date, hasTime: hasTime)
    }

    /// 「1,280」「NT$1,280」「-45」「(45)」「+300」「1,280.00 元」「TWD 86」。空白或「-」回傳 nil
    static func amount(_ text: String) -> Double? {
        var s = ReceiptLayoutParser.normalize(text).uppercased()
        for unit in ["NT$", "NTD", "TWD", "US$", "USD", "JPY", "$", "元", ",", " ", "\u{00A0}"] {
            s = s.replacingOccurrences(of: unit, with: "")
        }
        var negative = false
        if s.hasPrefix("("), s.hasSuffix(")") {
            negative = true
            s = String(s.dropFirst().dropLast())
        }
        if let c = s.first, "-–—−".contains(c) {
            negative.toggle()
            s.removeFirst()
        } else if s.hasPrefix("+") {
            s.removeFirst()
        }
        guard let first = s.first, first.isASCII, first.isNumber || first == ".",
              s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              let value = Double(s), value.isFinite else { return nil }
        return negative ? -value : value
    }

    private static func groups(_ pattern: String, in text: String) -> [Int?]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<m.numberOfRanges).map { i in Range(m.range(at: i), in: text).flatMap { Int(text[$0]) } }
    }
}
