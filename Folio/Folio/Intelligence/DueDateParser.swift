import Foundation

/// 從待辦的原文推期限。不靠模型：模型只負責把原文抄出來，日期一律由這裡算，算不出來就不填。
///
/// 相對日期以「筆記建立的時間」為準（上個月寫的「下週三」是那時候的下週三）。
/// 只寫「週三」不知道是這週還是下週：取最近的那一天，並標成推測，讓使用者確認。
struct DueGuess: Equatable, Sendable {
    var date: Date
    /// 推測的（例如只寫「週三」「下週」）：確認畫面會提醒
    var isGuess: Bool
}

enum DueDateParser {
    static func parse(_ text: String, reference: Date, calendar: Calendar = .current) -> DueGuess? {
        let text = text.replacingOccurrences(of: " ", with: "")
        guard !text.isEmpty else { return nil }
        var calendar = calendar
        calendar.firstWeekday = 2
        let today = calendar.startOfDay(for: reference)

        func day(_ offset: Int, from base: Date = today) -> Date {
            calendar.date(byAdding: .day, value: offset, to: base) ?? base
        }

        // 2026/12/20、2026-12-20、2026年12月20日
        if let m = match(#"(\d{4})[/\-.年](\d{1,2})[/\-.月](\d{1,2})"#, in: text),
           let date = make(year: Int(m[1]), month: Int(m[2]), day: Int(m[3]), calendar: calendar) {
            return DueGuess(date: date, isGuess: false)
        }
        // 12月20日、12/20（沒寫年份：取最近的未來，兩個月前的日期算明年）
        if let m = match(#"(\d{1,2})月(\d{1,2})[日號号]?"#, in: text) ?? match(#"(?<![\d/])(\d{1,2})/(\d{1,2})(?![\d/])"#, in: text),
           let month = Int(m[1]), let dayNumber = Int(m[2]) {
            let year = calendar.component(.year, from: today)
            if var date = make(year: year, month: month, day: dayNumber, calendar: calendar) {
                if date < day(-60) { date = make(year: year + 1, month: month, day: dayNumber, calendar: calendar) ?? date }
                return DueGuess(date: date, isGuess: false)
            }
        }
        // N 天後、N 天內
        if let m = match(#"([0-9一二兩两三四五六七八九十]+)天(後|后|內|内|之內|之内)"#, in: text), let n = number(m[1]) {
            return DueGuess(date: day(n), isGuess: false)
        }
        if text.contains("大後天") || text.contains("大后天") { return DueGuess(date: day(3), isGuess: false) }
        if text.contains("後天") || text.contains("后天") { return DueGuess(date: day(2), isGuess: false) }
        if text.contains("明天") || text.contains("明日") || text.contains("明早") || text.contains("明晚") {
            return DueGuess(date: day(1), isGuess: false)
        }
        if text.contains("今天") || text.contains("今日") || text.contains("今晚") {
            return DueGuess(date: today, isGuess: false)
        }

        // 下下週X、下週X、這週X、週X
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let weekWord = #"(週|周|星期|禮拜|礼拜)"#
        if let m = match(#"下下"# + weekWord + #"([一二三四五六日天])"#, in: text), let index = weekday(m[2]) {
            return DueGuess(date: day(14 + index, from: weekStart), isGuess: false)
        }
        if let m = match(#"下(個)?"# + weekWord + #"([一二三四五六日天])"#, in: text), let index = weekday(m[3]) {
            return DueGuess(date: day(7 + index, from: weekStart), isGuess: false)
        }
        if let m = match(#"(這|这|本)(個)?"# + weekWord + #"([一二三四五六日天])"#, in: text), let index = weekday(m[4]) {
            return DueGuess(date: day(index, from: weekStart), isGuess: false)
        }
        if let m = match(weekWord + #"([一二三四五六日天])"#, in: text), let index = weekday(m[2]) {
            var date = day(index, from: weekStart)
            if date < today { date = day(7, from: date) }
            return DueGuess(date: date, isGuess: true)
        }
        if match(#"下(個)?"# + weekWord, in: text) != nil {
            // 只寫「下週」：先放下週一，標成推測
            return DueGuess(date: day(7, from: weekStart), isGuess: true)
        }
        if text.contains("週末") || text.contains("周末") {
            var date = day(5, from: weekStart)
            if date < today { date = day(7, from: date) }
            return DueGuess(date: date, isGuess: true)
        }
        if text.contains("月底") {
            let month = calendar.dateInterval(of: .month, for: today)
            let end = month.map { calendar.date(byAdding: .day, value: -1, to: $0.end) ?? today } ?? today
            return DueGuess(date: calendar.startOfDay(for: end), isGuess: false)
        }
        return nil
    }

    // MARK: - 工具

    private static func make(year: Int?, month: Int?, day: Int?, calendar: Calendar) -> Date? {
        guard let year, let month, let day, (1...12).contains(month), (1...31).contains(day) else { return nil }
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components),
              calendar.component(.month, from: date) == month else { return nil }
        return calendar.startOfDay(for: date)
    }

    /// 週一＝0 … 週日＝6
    private static func weekday(_ text: String) -> Int? {
        ["一": 0, "二": 1, "三": 2, "四": 3, "五": 4, "六": 5, "日": 6, "天": 6][text]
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

    private static func match(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let result = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<result.numberOfRanges).map { index in
            Range(result.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }
}
