import AtmosCore
import Foundation

/// 數字、時間的格式。單位：°C、mm、mm/h、km/h、hPa、km（規劃書指定）。
enum Fmt {
    static func temp(_ v: Double?) -> String {
        guard let v else { return "—" }
        return "\(Int(v.rounded()).formatted())°"
    }

    static func number(_ v: Double, digits: Int = 1) -> String {
        v.formatted(.number.precision(.fractionLength(0...digits)))
    }

    static func percent(_ v: Double?) -> String {
        guard let v else { return "—" }
        return "\(Int(v.rounded()))%"
    }

    static func mm(_ v: Double?) -> String {
        guard let v else { return "—" }
        return "\(number(v)) mm"
    }

    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    /// 「下午3時」
    static func hour(_ d: Date) -> String { d.formatted(.dateTime.hour()) }

    /// 「週五」
    static func weekday(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated)) }

    /// 「12月11日 週五」
    static func day(_ d: Date) -> String { d.formatted(.dateTime.month().day().weekday(.abbreviated)) }

    static func ago(_ d: Date, now: Date = Date()) -> String {
        let m = Int(now.timeIntervalSince(d) / 60)
        if m < 1 { return "剛剛" }
        if m < 60 { return "\(m) 分鐘前" }
        if m < 60 * 24 { return "\(m / 60) 小時前" }
        return d.formatted(date: .abbreviated, time: .shortened)
    }

    static func distance(_ meters: Double) -> String {
        Measurement(value: meters / 1000, unit: UnitLength.kilometers)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))))
    }

    /// km/h
    static func wind(_ kmh: Double?) -> String {
        guard let kmh else { return "—" }
        return "\(Int(kmh.rounded())) km/h"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds / 60)
        return "\(m / 60) 小時 \(m % 60) 分"
    }

    /// 風向（度，風從哪裡來）→ 十六方位的中文。
    static func compass(_ deg: Double?) -> String? {
        guard let deg else { return nil }
        let names = ["北", "北北東", "東北", "東北東", "東", "東南東", "東南", "南南東",
                     "南", "南南西", "西南", "西南西", "西", "西北西", "西北", "北北西"]
        let i = Int(((deg.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 22.5).rounded()) % 16
        return names[i] + "風"
    }

    static let taipeiCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = Taipei.timeZone
        c.locale = Locale(identifier: "zh_TW")
        return c
    }()
}

enum Units {
    static func kmh(fromMS v: Double?) -> Double? { v.map { $0 * 3.6 } }
}
