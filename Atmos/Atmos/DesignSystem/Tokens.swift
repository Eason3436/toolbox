import AtmosCore
import SwiftUI

/// Atmos Design System 2.0 的基本單位。數值是起點，畫面上看過再調（見 docs/DESIGN_SYSTEM.md）。
enum Spacing {
    /// 頁面左右留白
    static let page: CGFloat = 20
    /// 卡片之間
    static let cardGap: CGFloat = 12
    /// 卡片內距
    static let cardPadding: CGFloat = 16
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 20
    static let xl: CGFloat = 28
    /// 底部浮動導覽列的高度（內容要留這麼多，不能被擋住）
    static let bottomBar: CGFloat = 76
}

enum Radius {
    static let card: CGFloat = 24
    static let small: CGFloat = 14
    static let control: CGFloat = 22
}

/// 字體：全部是系統字，數字用等寬數字，能跟著 Dynamic Type 放大。
enum AtmosFont {
    /// 主氣溫（細字重）；大小由畫面用 @ScaledMetric 決定。
    static func hero(_ size: CGFloat) -> Font { .system(size: size, weight: .thin).monospacedDigit() }
    /// 卡片裡的主要數值（28 pt 起）
    static let metric = Font.system(.title, design: .default).weight(.medium).monospacedDigit()
    static let metricLarge = Font.system(.largeTitle, design: .default).weight(.medium).monospacedDigit()
    /// 區塊標題（17 pt）
    static let section = Font.headline
    /// 卡片標題（15 pt）
    static let cardTitle = Font.subheadline.weight(.semibold)
    static let body = Font.body
    /// 次要資訊（13–15 pt）
    static let secondary = Font.subheadline
    static let caption = Font.footnote
}

/// 語意色彩。卡片疊在動態天空上，文字一律白色系；強調色依資料種類固定。
enum AtmosColor {
    static let primaryText = Color.white
    static let secondaryText = Color.white.opacity(0.72)
    static let tertiaryText = Color.white.opacity(0.5)
    static let hairline = Color.white.opacity(0.14)

    /// 降雨：藍到青
    static let rain = Color(red: 0.36, green: 0.72, blue: 1.0)
    static let rainLight = Color(red: 0.55, green: 0.86, blue: 1.0)
    static let rainDeep = Color(red: 0.22, green: 0.48, blue: 1.0)
    /// 降雨機率的字
    static let probability = Color(red: 0.5, green: 0.84, blue: 1.0)
    /// 警示（特報）與警報
    static let advisory = Color(red: 1.0, green: 0.72, blue: 0.2)
    static let warning = Color(red: 1.0, green: 0.36, blue: 0.3)
    /// 估計資料（雷達外延）的標示
    static let estimate = Color(red: 0.62, green: 0.9, blue: 0.95)

    /// 氣溫色帶：冷 → 熱。用在一週預報的區間條、詳細頁的曲線。
    static func temperature(_ t: Double) -> Color {
        let stops: [(Double, (Double, Double, Double))] = [
            (0, (0.42, 0.55, 1.0)), (10, (0.38, 0.78, 0.98)), (16, (0.4, 0.86, 0.72)),
            (22, (0.72, 0.9, 0.36)), (27, (1.0, 0.82, 0.25)), (31, (1.0, 0.58, 0.2)), (35, (1.0, 0.33, 0.25)),
        ]
        guard let first = stops.first, let last = stops.last else { return .white }
        if t <= first.0 { return Color(red: first.1.0, green: first.1.1, blue: first.1.2) }
        if t >= last.0 { return Color(red: last.1.0, green: last.1.1, blue: last.1.2) }
        for i in 0..<(stops.count - 1) where t >= stops[i].0 && t <= stops[i + 1].0 {
            let a = stops[i], b = stops[i + 1]
            let k = (t - a.0) / (b.0 - a.0)
            return Color(red: a.1.0 + (b.1.0 - a.1.0) * k, green: a.1.1 + (b.1.1 - a.1.1) * k, blue: a.1.2 + (b.1.2 - a.1.2) * k)
        }
        return .white
    }

    /// 環境部 AQI 官方色。
    static func aqi(_ c: AQICategory) -> Color {
        switch c {
        case .good: Color(red: 0, green: 0.894, blue: 0)
        case .moderate: Color(red: 1, green: 1, blue: 0)
        case .sensitive: Color(red: 1, green: 0.494, blue: 0)
        case .unhealthy: Color(red: 1, green: 0, blue: 0)
        case .veryUnhealthy: Color(red: 0.561, green: 0.247, blue: 0.592)
        case .hazardous: Color(red: 0.494, green: 0, blue: 0.137)
        }
    }

    /// 紫外線分級色（WHO／中央氣象署）。
    static func uv(_ c: UVCategory) -> Color {
        switch c {
        case .low: Color(red: 0.306, green: 0.706, blue: 0)
        case .moderate: Color(red: 0.973, green: 0.714, blue: 0)
        case .high: Color(red: 0.973, green: 0.349, blue: 0)
        case .veryHigh: Color(red: 0.847, green: 0, blue: 0.114)
        case .extreme: Color(red: 0.6, green: 0.549, blue: 1)
        }
    }

    static func rgba(_ c: RGBA) -> Color {
        Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255).opacity(Double(c.a) / 255)
    }
}

extension AQICategory {
    /// 環境部對一般民眾的活動建議（官方文字精簡）。
    var advice: String {
        switch self {
        case .good: "正常戶外活動"
        case .moderate: "極特殊敏感族群建議注意可能的咳嗽或呼吸急促症狀，但仍可正常戶外活動"
        case .sensitive: "一般民眾如有不適，應考慮減少戶外活動；敏感族群建議減少體力消耗及戶外活動"
        case .unhealthy: "一般民眾如有不適，應減少體力消耗，特別是減少戶外活動"
        case .veryUnhealthy: "一般民眾應減少戶外活動"
        case .hazardous: "一般民眾應避免戶外活動，室內應緊閉門窗，必要外出應配戴口罩等防護用具"
        }
    }
}
