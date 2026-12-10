import Foundation

/// 把鄉鎮預報整理成畫面要的樣子。只挑、只分組，不內插：
/// 3 小時的時段就是 3 小時，不補成逐時。
public enum ForecastDigest {
    /// 逐時列：氣溫、體感（時間點）。從現在前 1 小時起、往後 `hours` 小時。
    public static func points(_ f: TownshipForecast, now: Date, hours: Double = 24) -> [ForecastEntry] {
        let from = now.addingTimeInterval(-3600), to = now.addingTimeInterval(hours * 3600)
        return f.points.filter { $0.start >= from && $0.start <= to && $0.temperature != nil }
    }

    /// 降雨機率、天氣現象的 3 小時時段（含正在進行的那段）。
    public static func periods(_ f: TownshipForecast, now: Date, hours: Double = 24) -> [ForecastEntry] {
        let to = now.addingTimeInterval(hours * 3600)
        return f.periods.filter { ($0.end ?? $0.start) > now && $0.start < to }
    }

    /// 最接近現在的時間點（拿體感溫度、濕度用）。超過 90 分鐘就不算。
    public static func nearestPoint(_ f: TownshipForecast, now: Date, has: (ForecastEntry) -> Bool) -> ForecastEntry? {
        f.points.filter(has)
            .min { abs($0.start.timeIntervalSince(now)) < abs($1.start.timeIntervalSince(now)) }
            .flatMap { abs($0.start.timeIntervalSince(now)) <= 90 * 60 ? $0 : nil }
    }

    /// 一週預報的一天：白天（06–18）、晚上（18–隔天 06）兩個 12 小時時段。
    public struct Day: Sendable, Equatable, Identifiable {
        public var date: Date              // 當天 00:00（台灣時間）
        public var day: ForecastEntry?
        public var night: ForecastEntry?
        public var id: Date { date }

        public var high: Double? { [day?.maxTemperature, night?.maxTemperature].compactMap { $0 }.max() }
        public var low: Double? { [day?.minTemperature, night?.minTemperature].compactMap { $0 }.min() }
        /// 白天、晚上較高的降雨機率。
        public var precipitationProbability: Double? {
            [day?.precipitationProbability, night?.precipitationProbability].compactMap { $0 }.max()
        }
        /// 代表的天氣：有白天用白天。
        public var main: ForecastEntry? { day ?? night }
        public var uvIndex: Double? { day?.uvIndex }
    }

    public static func days(_ week: TownshipForecast) -> [Day] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = Taipei.timeZone
        var byDay: [Date: Day] = [:]
        for p in week.periods {
            let hour = cal.component(.hour, from: p.start)
            // 晚上時段從 18 點開始；凌晨開始的（例如 00–06）算前一天晚上
            let anchor = hour < 6 ? p.start.addingTimeInterval(-6 * 3600) : p.start
            let day = cal.startOfDay(for: anchor)
            var d = byDay[day] ?? Day(date: day)
            if hour >= 6 && hour < 18 { d.day = p } else { d.night = p }
            byDay[day] = d
        }
        return byDay.values.sorted { $0.date < $1.date }
    }

    /// 今天的最高／最低溫：一週預報今天（含今晚）的時段，加上 3 天預報今天剩下的時間點。
    public static func todayRange(threeDay: TownshipForecast?, week: TownshipForecast?, now: Date) -> (high: Double, low: Double)? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = Taipei.timeZone
        var temps: [Double] = []
        if let week, let today = days(week).first(where: { cal.isDate($0.date, inSameDayAs: now) }) {
            temps += [today.high, today.low].compactMap { $0 }
        }
        if let threeDay {
            temps += threeDay.points.filter { cal.isDate($0.start, inSameDayAs: now) }.compactMap(\.temperature)
        }
        guard let hi = temps.max(), let lo = temps.min() else { return nil }
        return (hi, lo)
    }
}

extension ForecastDigest.Day {
    init(date: Date) { self.date = date }
}

/// CWA 天氣現象 → SF Symbol。先看文字（比代碼穩），再看代碼。
public enum WeatherSymbol {
    public static func name(weather: String?, code: Int? = nil, daytime: Bool = true) -> String {
        let w = weather ?? ""
        if w.contains("雷") { return "cloud.bolt.rain.fill" }
        if w.contains("雪") { return "cloud.snow.fill" }
        if w.contains("雨") {
            if w.contains("晴") { return daytime ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill" }
            return w.contains("大雨") || w.contains("豪雨") ? "cloud.heavyrain.fill" : "cloud.rain.fill"
        }
        if w.contains("霧") { return "cloud.fog.fill" }
        if w.contains("陰") { return "smoke.fill" }
        if w.contains("雲") {
            if w.contains("晴") { return daytime ? "cloud.sun.fill" : "cloud.moon.fill" }
            return "cloud.fill"
        }
        if w.contains("晴") { return daytime ? "sun.max.fill" : "moon.stars.fill" }
        guard let code else { return "cloud.fill" }
        switch code {
        case 1: return daytime ? "sun.max.fill" : "moon.stars.fill"
        case 2, 3: return daytime ? "cloud.sun.fill" : "cloud.moon.fill"
        case 4, 5, 6: return "cloud.fill"
        case 7: return "smoke.fill"
        case 15...18, 33...36, 41: return "cloud.bolt.rain.fill"
        case 23, 37, 42: return "cloud.snow.fill"
        case 24...28: return "cloud.fog.fill"
        default: return "cloud.rain.fill"
        }
    }

    /// 天氣現象粗分，給背景配色用。
    public enum Kind: String, Sendable { case clear, cloudy, overcast, rain, storm, fog }

    public static func kind(weather: String?) -> Kind {
        let w = weather ?? ""
        if w.contains("雷") { return .storm }
        if w.contains("雨") || w.contains("雪") { return .rain }
        if w.contains("霧") { return .fog }
        if w.contains("陰") { return .overcast }
        if w.contains("雲") { return .cloudy }
        return .clear
    }
}

/// 短時降雨的文字（畫面、即時動態共用）。分鐘數一律取整到 5 分鐘，不假裝精準到分。
public struct RainSummary: Sendable, Equatable {
    public var headline: String
    /// 第二行：雨強、信心、來源。
    public var detail: String
    /// 動態島精簡區的短字（2–4 個字）。
    public var compact: String
    /// 倒數到這個時間（即將下雨：開始；下雨中：雨停）。
    public var countdownTo: Date?

    public static func make(_ f: RainForecast, now: Date) -> RainSummary {
        func mins(_ d: Date) -> Int { max(0, Int((d.timeIntervalSince(now) / 60 / 5).rounded()) * 5) }
        func span(_ w: TimeWindow) -> String {
            let a = mins(w.earliest), b = max(mins(w.latest), a + 5)
            return a == 0 ? "\(b) 分鐘內" : "約 \(a)–\(b) 分鐘後"
        }
        let conf = "信心" + ["低", "中", "高"][f.confidence.rawValue]
        let peak = f.segments.compactMap(\.intensity).max() ?? .none
        let source = f.sources.contains(.radarExtrapolation) ? "雷達外延（App 估計）" : "CWA 1 小時預報"

        switch f.state {
        case .approaching:
            if let w = f.onsetWindow, w.latest <= now {
                return RainSummary(headline: "預估已經開始下雨", detail: [peak.label, conf, source].joined(separator: " · "),
                                   compact: "下雨", countdownTo: nil)
            }
            if let w = f.onsetWindow {
                return RainSummary(headline: span(w) + "開始下雨", detail: [peak.label, conf, source].joined(separator: " · "),
                                   compact: "\(max(mins(w.earliest), 5))分", countdownTo: w.earliest)
            }
            let acc = f.cwaAccumulation1h.map { "未來 1 小時累積約 \($0.formatted(.number.precision(.fractionLength(0...1)))) mm" }
            return RainSummary(headline: "未來 1 小時可能下雨", detail: [acc, conf, "CWA 1 小時預報"].compactMap { $0 }.joined(separator: " · "),
                               compact: "可能", countdownTo: nil)
        case .intensifying:
            let level = f.segments.prefix(4).compactMap(\.intensity).max() ?? .moderate
            return RainSummary(headline: "雨勢會變大", detail: ["接下來可能有\(level.label)", conf].joined(separator: " · "),
                               compact: "變大", countdownTo: nil)
        case .raining, .easing:
            if let w = f.endWindow, w.latest <= now {
                return RainSummary(headline: "預估雨已經停了", detail: conf, compact: "雨停", countdownTo: nil)
            }
            if f.state == .easing {
                let end = f.endWindow.map { span($0) + "雨停" } ?? "雨勢減弱"
                return RainSummary(headline: "雨快停了", detail: [end, conf].joined(separator: " · "),
                                   compact: "將停", countdownTo: f.endWindow?.earliest)
            }
            let end = f.endWindow.map { span($0) + "雨停" } ?? "未來一小時雨勢持續"
            return RainSummary(headline: "正在下\(peak == .none ? "雨" : peak.label)", detail: [end, conf].joined(separator: " · "),
                               compact: "下雨", countdownTo: f.endWindow?.earliest)
        case .ended:
            return RainSummary(headline: "雨停了", detail: "接下來一小時沒有雨 · \(conf)", compact: "雨停", countdownTo: nil)
        case .dry:
            if f.sources.contains(.radarExtrapolation) {
                return RainSummary(headline: "未來一小時沒有雨", detail: [conf, source].joined(separator: " · "), compact: "無雨", countdownTo: nil)
            }
            return RainSummary(headline: "未來 1 小時預報無雨", detail: "只有 1 小時累積量，沒有逐分鐘資料", compact: "無雨", countdownTo: nil)
        case .stale:
            return RainSummary(headline: "雷達資料過舊", detail: "暫時無法預估降雨時間", compact: "過舊", countdownTo: nil)
        case .unknown:
            return RainSummary(headline: "沒有降雨資料", detail: "連不上 CWA 或這裡在雷達範圍外", compact: "—", countdownTo: nil)
        }
    }
}

extension RainIntensity {
    /// App 自訂分級的名稱（不是 CWA 的「大雨／豪雨」特報定義）。
    public var label: String {
        switch self {
        case .none: "無雨"
        case .light: "小雨"
        case .moderate: "中雨"
        case .heavy: "大雨"
        case .violent: "豪大雨"
        }
    }
}

extension TownDirectory {
    /// 從地址文字找鄉鎮（反向地理編碼的完整地址，例如「110臺灣臺北市信義區…」）。
    public static func match(address: String) -> Town? {
        let a = normalize(address)
        if let exact = all.filter({ a.contains($0.fullName) }).max(by: { $0.fullName.count < $1.fullName.count }) {
            return exact
        }
        return all.filter { a.contains($0.county) && a.contains($0.town) }
            .max { $0.fullName.count < $1.fullName.count }
    }
}
