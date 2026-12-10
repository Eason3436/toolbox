import Foundation

/// 日出日落（App 計算，NOAA 太陽位置演算法；與 CWA 天文資料誤差約 1–2 分鐘）。
public enum Sun {
    public struct Times: Sendable, Equatable {
        public var sunrise: Date
        public var sunset: Date
    }

    /// `day` 那一天（台灣時間）的日出、日落。極區沒有日出日落時回傳 nil。
    public static func times(on day: Date, at c: Coordinate, timeZone: TimeZone = Taipei.timeZone) -> Times? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let start = cal.startOfDay(for: day)
        guard let rise = event(start: start, c: c, rising: true, cal: cal),
              let set = event(start: start, c: c, rising: false, cal: cal) else { return nil }
        return Times(sunrise: rise, sunset: set)
    }

    /// 現在是不是白天。
    public static func isDaytime(_ date: Date, at c: Coordinate) -> Bool {
        guard let t = times(on: date, at: c) else { return true }
        return date >= t.sunrise && date < t.sunset
    }

    private static func event(start: Date, c: Coordinate, rising: Bool, cal: Calendar) -> Date? {
        // 先用當天中午估一次，再用結果迭代一次
        var t = start.addingTimeInterval(12 * 3600)
        for _ in 0..<2 {
            guard let minutes = utcMinutes(at: t, c: c, rising: rising) else { return nil }
            var utcCal = Calendar(identifier: .gregorian)
            utcCal.timeZone = TimeZone(identifier: "UTC")!
            let utcDay = utcCal.startOfDay(for: t)
            var candidate = utcDay.addingTimeInterval(minutes * 60)
            // 落在別的本地日期就前後調一天
            if candidate < start { candidate += 86400 }
            if candidate >= start.addingTimeInterval(86400) { candidate -= 86400 }
            t = candidate
        }
        return t
    }

    private static func utcMinutes(at date: Date, c: Coordinate, rising: Bool) -> Double? {
        let jd = date.timeIntervalSince1970 / 86400 + 2440587.5
        let jc = (jd - 2451545) / 36525
        let rad = Double.pi / 180
        let l0 = (280.46646 + jc * (36000.76983 + jc * 0.0003032)).truncatingRemainder(dividingBy: 360)
        let m = 357.52911 + jc * (35999.05029 - 0.0001537 * jc)
        let e = 0.016708634 - jc * (0.000042037 + 0.0000001267 * jc)
        let center = sin(m * rad) * (1.914602 - jc * (0.004817 + 0.000014 * jc))
            + sin(2 * m * rad) * (0.019993 - 0.000101 * jc) + sin(3 * m * rad) * 0.000289
        let trueLong = l0 + center
        let omega = 125.04 - 1934.136 * jc
        let appLong = trueLong - 0.00569 - 0.00478 * sin(omega * rad)
        let obliq0 = 23 + (26 + (21.448 - jc * (46.815 + jc * (0.00059 - jc * 0.001813))) / 60) / 60
        let obliq = obliq0 + 0.00256 * cos(omega * rad)
        let decl = asin(sin(obliq * rad) * sin(appLong * rad)) / rad
        let y = pow(tan(obliq * rad / 2), 2)
        let eqTime = 4 * (y * sin(2 * l0 * rad) - 2 * e * sin(m * rad) + 4 * e * y * sin(m * rad) * cos(2 * l0 * rad)
            - 0.5 * y * y * sin(4 * l0 * rad) - 1.25 * e * e * sin(2 * m * rad)) / rad
        let cosH = cos(90.833 * rad) / (cos(c.latitude * rad) * cos(decl * rad)) - tan(c.latitude * rad) * tan(decl * rad)
        guard cosH >= -1, cosH <= 1 else { return nil }
        let ha = acos(cosH) / rad
        let noon = 720 - 4 * c.longitude - eqTime
        return rising ? noon - 4 * ha : noon + 4 * ha
    }
}
