import Foundation

/// 自然語言搜尋：把「上星期寫的辯論筆記」拆成「時間：上週」＋「關鍵字：辯論」。
/// 用規則而不是模型：每打一個字都要算，必須快，而且結果要可預期。語意相近的部分交給 Spotlight 的語意搜尋。
struct SearchIntent: Equatable, Sendable {
    /// 去掉時間、語助詞之後的關鍵字（可能是空的：只有時間條件）
    var terms: String
    var range: DateInterval?
    /// 畫面顯示「理解為：上週」
    var rangeLabel: String?

    var hasFilters: Bool { range != nil }
}

enum QueryInterpreter {
    /// 時間詞（長的放前面，免得「上個月」被「上個」之類吃掉）
    private static let rangeWords: [(words: [String], kind: RangeKind)] = [
        (["今天", "今日"], .today),
        (["昨天", "昨日"], .yesterday),
        (["前天"], .dayBeforeYesterday),
        (["這個星期", "這星期", "這禮拜", "這週", "本週", "这周", "這周"], .thisWeek),
        (["上個星期", "上星期", "上禮拜", "上週", "上周", "上个星期"], .lastWeek),
        (["這個月", "本月", "这个月"], .thisMonth),
        (["上個月", "上月", "上个月"], .lastMonth),
        (["今年"], .thisYear),
        (["最近", "近期", "這幾天"], .recent),
    ]

    private enum RangeKind {
        case today, yesterday, dayBeforeYesterday, thisWeek, lastWeek, thisMonth, lastMonth, thisYear, recent
        case lastDays(Int)
    }

    /// 拿掉後不影響意思的詞
    private static let fillers = [
        "幫我找", "找一下", "我寫過的", "我寫的", "寫過的", "寫的", "有關", "關於", "相關的", "相關", "的筆記", "筆記",
        "那篇", "那些", "哪些", "提到", "裡面", "內容", "給我", "有沒有", "什麼", "嗎", "呢", "的頁面", "頁面", "編輯過的", "改過的",
    ]

    static func interpret(_ query: String, now: Date = .now, calendar: Calendar = .current) -> SearchIntent {
        var text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var intent = SearchIntent(terms: "")
        var calendar = calendar
        calendar.firstWeekday = 2

        // 最近 N 天、過去 N 天、前 N 天
        if let match = firstMatch(#"(最近|過去|过去|前)\s*([0-9一二兩两三四五六七八九十]+)\s*(天|日)"#, in: text),
           let days = number(match.groups[2]), days > 0 {
            intent.range = range(.lastDays(days), now: now, calendar: calendar)
            intent.rangeLabel = "最近 \(days) 天"
            text.removeSubrange(match.range)
        } else {
            outer: for (words, kind) in rangeWords {
                for word in words {
                    if let found = text.range(of: word) {
                        intent.range = range(kind, now: now, calendar: calendar)
                        intent.rangeLabel = label(kind)
                        text.removeSubrange(found)
                        break outer
                    }
                }
            }
        }

        for filler in fillers {
            text = text.replacingOccurrences(of: filler, with: " ")
        }
        // 前後殘留的「的」「在」
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0..<2 {
            for particle in ["的"] {
                if cleaned.hasPrefix(particle) { cleaned.removeFirst() }
                if cleaned.hasSuffix(particle) { cleaned.removeLast() }
                cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        intent.terms = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // 整句都是語助詞：當成一般關鍵字搜尋，不要什麼都找不到
        if intent.terms.isEmpty, !intent.hasFilters {
            intent.terms = query.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return intent
    }

    private static func range(_ kind: RangeKind, now: Date, calendar: Calendar) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        func days(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: today) ?? today }
        let tomorrow = days(1)
        switch kind {
        case .today: return DateInterval(start: today, end: tomorrow)
        case .yesterday: return DateInterval(start: days(-1), end: today)
        case .dayBeforeYesterday: return DateInterval(start: days(-2), end: days(-1))
        case .thisWeek:
            return DateInterval(start: calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today, end: tomorrow)
        case .lastWeek:
            let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
            return DateInterval(start: calendar.date(byAdding: .day, value: -7, to: start) ?? start, end: start)
        case .thisMonth:
            return DateInterval(start: calendar.dateInterval(of: .month, for: today)?.start ?? today, end: tomorrow)
        case .lastMonth:
            let start = calendar.dateInterval(of: .month, for: today)?.start ?? today
            return DateInterval(start: calendar.date(byAdding: .month, value: -1, to: start) ?? start, end: start)
        case .thisYear:
            return DateInterval(start: calendar.dateInterval(of: .year, for: today)?.start ?? today, end: tomorrow)
        case .recent: return DateInterval(start: days(-14), end: tomorrow)
        case .lastDays(let n): return DateInterval(start: days(-n), end: tomorrow)
        }
    }

    private static func label(_ kind: RangeKind) -> String {
        switch kind {
        case .today: "今天"
        case .yesterday: "昨天"
        case .dayBeforeYesterday: "前天"
        case .thisWeek: "這週"
        case .lastWeek: "上週"
        case .thisMonth: "這個月"
        case .lastMonth: "上個月"
        case .thisYear: "今年"
        case .recent: "最近兩週"
        case .lastDays(let n): "最近 \(n) 天"
        }
    }

    /// 阿拉伯數字或中文數字（到 99）
    static func number(_ text: String) -> Int? {
        if let value = Int(text) { return value }
        let digits: [Character: Int] = ["一": 1, "二": 2, "兩": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        if text == "十" { return 10 }
        let parts = text.split(separator: "十", omittingEmptySubsequences: false)
        if parts.count == 2 {
            let tens = parts[0].isEmpty ? 1 : (parts[0].first.flatMap { digits[$0] } ?? 0)
            let ones = parts[1].isEmpty ? 0 : (parts[1].first.flatMap { digits[$0] } ?? 0)
            return tens * 10 + ones
        }
        if text.count == 1, let first = text.first { return digits[first] }
        return nil
    }

    private struct Match {
        var range: Range<String.Index>
        var groups: [String]
    }

    private static func firstMatch(_ pattern: String, in text: String) -> Match? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let result = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(result.range, in: text) else { return nil }
        let groups = (0..<result.numberOfRanges).map { index in
            Range(result.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
        return Match(range: range, groups: groups)
    }
}
