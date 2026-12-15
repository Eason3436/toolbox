import Foundation

/// 全 App 共用的事件時間格式（使用者 2026-12-14 指定）：
/// - 相差 0–59 秒：「剛剛」
/// - 1–59 分鐘：「N 分鐘前」（向下取整；跨午夜也一樣，優先於日期判斷）
/// - 滿 60 分鐘、同一個當地曆日：「上午／下午 h:mm」（不加「今天」）
/// - 同一年的其他日期：「M 月 d 日 上午／下午 h:mm」
/// - 不同年：「yyyy 年 M 月 d 日 上午／下午 h:mm」
/// 精度到分鐘、不顯示秒；12 小時制，午夜是「上午 12:00」、正午是「下午 12:00」；用裝置時區。
/// 未來的時間（伺服器時鐘快一點）：60 秒內算「剛剛」，更久就直接寫日期時間，不寫「N 分鐘後」。
/// 沒有時間就由呼叫端顯示「沒有時間紀錄」，不拿現在時間代替。
public enum AdaptiveTime {
    public static func string(_ date: Date, now: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds > -60, seconds < 60 { return "剛剛" }
        if seconds >= 60, seconds < 3600 {
            return "\(Int(seconds / 60)) 分鐘前"
        }
        return absolute(date, now: now, timeZone: timeZone)
    }

    /// 不看相對時間的寫法（同一天只寫時間、同年寫月日、不同年加年份）。
    public static func absolute(_ date: Date, now: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        let time = clock(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
        if parts.year == today.year, parts.month == today.month, parts.day == today.day {
            return time
        }
        let monthDay = "\(parts.month ?? 1) 月 \(parts.day ?? 1) 日"
        if parts.year == today.year {
            return "\(monthDay) \(time)"
        }
        return "\(parts.year ?? 0) 年 \(monthDay) \(time)"
    }

    /// 「上午 8:03」「下午 12:00」「上午 12:05」。
    public static func clock(hour: Int, minute: Int) -> String {
        let period = hour < 12 ? "上午" : "下午"
        let hour12 = hour % 12 == 0 ? 12 : hour % 12
        let minuteText = minute < 10 ? "0\(minute)" : "\(minute)"
        return "\(period) \(hour12):\(minuteText)"
    }

    /// VoiceOver 用的完整說法（不省略日期）。
    public static func accessibilityString(_ date: Date, now: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let short = string(date, now: now, timeZone: timeZone)
        if short == "剛剛" || short.hasSuffix("分鐘前") { return short }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return "\(parts.year ?? 0) 年 \(parts.month ?? 1) 月 \(parts.day ?? 1) 日 \(clock(hour: parts.hour ?? 0, minute: parts.minute ?? 0))"
    }

    /// 相對時間下一次會變的時刻（給畫面排下一次更新）：一小時內每分鐘、之後到下一個整點或隔天就夠了，
    /// 但為了簡單、也為了跨日正確，一律回傳下一個整分。
    public static func nextMinute(after now: Date) -> Date {
        let seconds = now.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (seconds / 60).rounded(.down) * 60 + 60)
    }
}
