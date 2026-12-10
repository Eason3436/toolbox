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

    /// 民用曙光、暮光（太陽在地平線下 6°）。
    public static func civilTwilight(on day: Date, at c: Coordinate, timeZone: TimeZone = Taipei.timeZone) -> Times? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let start = cal.startOfDay(for: day)
        guard let dawn = event(start: start, c: c, rising: true, cal: cal, zenith: 96),
              let dusk = event(start: start, c: c, rising: false, cal: cal, zenith: 96) else { return nil }
        return Times(sunrise: dawn, sunset: dusk)
    }

    /// 太陽仰角（度，地平線＝0，正值在地平線上；不含大氣折射）。
    public static func elevation(at date: Date, at c: Coordinate) -> Double {
        let p = position(date)
        let rad = Double.pi / 180
        let utcMinutes = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86400) / 60
        let trueSolarTime = (utcMinutes + p.eqTime + 4 * c.longitude).truncatingRemainder(dividingBy: 1440)
        var hourAngle = trueSolarTime / 4 - 180
        if hourAngle < -180 { hourAngle += 360 }
        let cosZ = sin(c.latitude * rad) * sin(p.decl * rad) + cos(c.latitude * rad) * cos(p.decl * rad) * cos(hourAngle * rad)
        return 90 - acos(min(1, max(-1, cosZ))) / rad
    }

    private static func position(_ date: Date) -> (decl: Double, eqTime: Double) {
        let jd = date.timeIntervalSince1970 / 86400 + 2440587.5
        let jc = (jd - 2451545) / 36525
        let rad = Double.pi / 180
        let l0 = (280.46646 + jc * (36000.76983 + jc * 0.0003032)).truncatingRemainder(dividingBy: 360)
        let m = 357.52911 + jc * (35999.05029 - 0.0001537 * jc)
        let e = 0.016708634 - jc * (0.000042037 + 0.0000001267 * jc)
        let center = sin(m * rad) * (1.914602 - jc * (0.004817 + 0.000014 * jc))
            + sin(2 * m * rad) * (0.019993 - 0.000101 * jc) + sin(3 * m * rad) * 0.000289
        let omega = 125.04 - 1934.136 * jc
        let appLong = l0 + center - 0.00569 - 0.00478 * sin(omega * rad)
        let obliq0 = 23 + (26 + (21.448 - jc * (46.815 + jc * (0.00059 - jc * 0.001813))) / 60) / 60
        let obliq = obliq0 + 0.00256 * cos(omega * rad)
        let decl = asin(sin(obliq * rad) * sin(appLong * rad)) / rad
        let y = pow(tan(obliq * rad / 2), 2)
        let eqTime = 4 * (y * sin(2 * l0 * rad) - 2 * e * sin(m * rad) + 4 * e * y * sin(m * rad) * cos(2 * l0 * rad)
            - 0.5 * y * y * sin(4 * l0 * rad) - 1.25 * e * e * sin(2 * m * rad)) / rad
        return (decl, eqTime)
    }

    private static func event(start: Date, c: Coordinate, rising: Bool, cal: Calendar, zenith: Double = 90.833) -> Date? {
        // 先用當天中午估一次，再用結果迭代一次
        var t = start.addingTimeInterval(12 * 3600)
        for _ in 0..<2 {
            guard let minutes = utcMinutes(at: t, c: c, rising: rising, zenith: zenith) else { return nil }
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

    private static func utcMinutes(at date: Date, c: Coordinate, rising: Bool, zenith: Double) -> Double? {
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
        let cosH = cos(zenith * rad) / (cos(c.latitude * rad) * cos(decl * rad)) - tan(c.latitude * rad) * tan(decl * rad)
        guard cosH >= -1, cosH <= 1 else { return nil }
        let ha = acos(cosH) / rad
        let noon = 720 - 4 * c.longitude - eqTime
        return rising ? noon - 4 * ha : noon + 4 * ha
    }
}
