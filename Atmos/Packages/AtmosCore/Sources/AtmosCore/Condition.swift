import Foundation

/// 統一的天氣狀況：CWA 的天氣現象文字、CWA 天氣代碼、Open-Meteo 的 WMO 代碼都換成這個。
/// 畫面的圖示、背景場景都只看它，不直接看各來源的原始代碼。
public enum Condition: String, Sendable, Codable, CaseIterable {
    case clear, mostlyClear, partlyCloudy, cloudy, overcast, fog
    case drizzle, lightRain, rain, heavyRain, showers, thunderstorm, snow

    public var label: String {
        switch self {
        case .clear: "晴"
        case .mostlyClear: "大致晴朗"
        case .partlyCloudy: "晴時多雲"
        case .cloudy: "多雲"
        case .overcast: "陰"
        case .fog: "霧"
        case .drizzle: "毛毛雨"
        case .lightRain: "小雨"
        case .rain: "雨"
        case .heavyRain: "大雨"
        case .showers: "陣雨"
        case .thunderstorm: "雷雨"
        case .snow: "雪"
        }
    }

    public var isWet: Bool {
        switch self {
        case .drizzle, .lightRain, .rain, .heavyRain, .showers, .thunderstorm, .snow: true
        default: false
        }
    }

    /// SF Symbol（多色）。
    public func symbol(daytime: Bool) -> String {
        switch self {
        case .clear: daytime ? "sun.max.fill" : "moon.stars.fill"
        case .mostlyClear, .partlyCloudy: daytime ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: "cloud.fill"
        case .overcast: "smoke.fill"
        case .fog: "cloud.fog.fill"
        case .drizzle: "cloud.drizzle.fill"
        case .lightRain, .rain: "cloud.rain.fill"
        case .heavyRain: "cloud.heavyrain.fill"
        case .showers: daytime ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case .thunderstorm: "cloud.bolt.rain.fill"
        case .snow: "cloud.snow.fill"
        }
    }

    /// CWA 的天氣現象文字（「多雲時陰短暫陣雨」）。先看最劇烈的字。
    public init?(cwaText text: String?) {
        guard let w = text, !w.isEmpty else { return nil }
        if w.contains("雷") { self = .thunderstorm }
        else if w.contains("雪") { self = .snow }
        else if w.contains("豪雨") || w.contains("大雨") { self = .heavyRain }
        else if w.contains("陣雨") { self = (w.contains("晴") ? .showers : .rain) }
        else if w.contains("毛毛雨") { self = .drizzle }
        else if w.contains("雨") { self = w.contains("短暫") || w.contains("小雨") ? .lightRain : .rain }
        else if w.contains("霧") || w.contains("霾") { self = .fog }
        else if w.contains("陰") { self = .overcast }
        else if w.contains("晴") && w.contains("雲") { self = .partlyCloudy }
        else if w.contains("雲") { self = .cloudy }
        else if w.contains("晴") { self = .clear }
        else { return nil }
    }

    /// CWA 鄉鎮預報的 WeatherCode（文字沒有時才用）。
    public init?(cwaCode code: Int?) {
        guard let code else { return nil }
        switch code {
        case 1: self = .clear
        case 2: self = .mostlyClear
        case 3: self = .partlyCloudy
        case 4, 5, 6: self = .cloudy
        case 7: self = .overcast
        case 8...14, 19...22, 29...32, 38, 39: self = .rain
        case 15...18, 33...36, 41: self = .thunderstorm
        case 23, 37, 42: self = .snow
        case 24...28: self = .fog
        default: return nil
        }
    }

    /// WMO 4677 天氣代碼（Open-Meteo）。
    public init?(wmo code: Int?) {
        guard let code else { return nil }
        switch code {
        case 0: self = .clear
        case 1: self = .mostlyClear
        case 2: self = .partlyCloudy
        case 3: self = .overcast
        case 45, 48: self = .fog
        case 51, 53, 55, 56, 57: self = .drizzle
        case 61, 66: self = .lightRain
        case 63: self = .rain
        case 65, 67: self = .heavyRain
        case 80, 81, 82: self = .showers
        case 71, 73, 75, 77, 85, 86: self = .snow
        case 95, 96, 99: self = .thunderstorm
        default: return nil
        }
    }
}

/// 紫外線指數分級（中央氣象署／環境部：0–2 低量、3–5 中量、6–7 高量、8–10 過量、11+ 危險）。
public enum UVCategory: Int, Sendable, Codable, CaseIterable, Comparable {
    case low, moderate, high, veryHigh, extreme

    public init(index: Double) {
        switch index.rounded() {
        case ..<3: self = .low
        case ..<6: self = .moderate
        case ..<8: self = .high
        case ..<11: self = .veryHigh
        default: self = .extreme
        }
    }

    public var label: String {
        switch self {
        case .low: "低量"
        case .moderate: "中量"
        case .high: "高量"
        case .veryHigh: "過量"
        case .extreme: "危險"
        }
    }

    /// 官方防護建議（精簡）。
    public var advice: String {
        switch self {
        case .low: "不需要特別防護"
        case .moderate: "外出戴帽子、太陽眼鏡，擦防曬"
        case .high: "10 點到 14 點少曬太陽，戴帽子、擦防曬"
        case .veryHigh: "盡量待在陰涼處，避免 10 點到 14 點外出"
        case .extreme: "避免外出；必須外出時全面防護"
        }
    }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public enum Thermo {
    /// 露點（Magnus 公式，−40～50 °C 誤差 < 0.4 °C）。這是用氣溫、濕度算出來的，不是觀測。
    public static func dewPoint(temperature t: Double, humidity rh: Double) -> Double? {
        guard rh > 0, rh <= 100 else { return nil }
        let a = 17.625, b = 243.04
        let g = log(rh / 100) + a * t / (b + t)
        return b * g / (a - g)
    }
}
