import AtmosCore
import SwiftUI

/// 今日頁的卡片：半透明材質疊在天空背景上。
struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }
}

/// 卡片標題：小字、次要色、前面一個符號。
struct CardTitle: View {
    var text: String
    var systemImage: String

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
    }
}

/// 天空背景：依天氣與日夜換色。漸層本身不動畫；換地點時淡入淡出（減少動態效果時直接換）。
struct SkyBackground: View {
    var kind: WeatherSymbol.Kind
    var daytime: Bool

    var body: some View {
        LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }

    private var colors: [Color] {
        func c(_ hex: UInt32) -> Color {
            Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        }
        let pair: (UInt32, UInt32)
        switch (kind, daytime) {
        case (.clear, true): pair = (0x2F6FBF, 0x6FA8DF)
        case (.clear, false): pair = (0x0B1530, 0x1E2D55)
        case (.cloudy, true): pair = (0x4E6F96, 0x8299B4)
        case (.cloudy, false): pair = (0x141C2C, 0x2A3346)
        case (.overcast, true): pair = (0x56616E, 0x7F8995)
        case (.overcast, false): pair = (0x171B22, 0x2C323B)
        case (.rain, true): pair = (0x3D4B5E, 0x627284)
        case (.rain, false): pair = (0x10151E, 0x252D3A)
        case (.storm, true): pair = (0x2D3340, 0x4A5160)
        case (.storm, false): pair = (0x0C0E14, 0x1E222C)
        case (.fog, true): pair = (0x6A747E, 0x959DA5)
        case (.fog, false): pair = (0x1C2026, 0x363C44)
        }
        return [c(pair.0), c(pair.1)]
    }
}

enum Fmt {
    /// 氣溫：整數＋°（規劃書：°C）。
    static func temp(_ v: Double?) -> String {
        guard let v else { return "—" }
        return "\(Int(v.rounded()).formatted())°"
    }

    static func number(_ v: Double, digits: Int = 1) -> String {
        v.formatted(.number.precision(.fractionLength(0...digits)))
    }

    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    static func hour(_ d: Date) -> String { d.formatted(.dateTime.hour()) }

    /// 「3 分鐘前」「1 小時前」。
    static func ago(_ d: Date, now: Date = Date()) -> String {
        let m = Int(now.timeIntervalSince(d) / 60)
        if m < 1 { return "剛剛" }
        if m < 60 { return "\(m) 分鐘前" }
        return "\(m / 60) 小時前"
    }

    static func distance(_ meters: Double) -> String {
        Measurement(value: meters / 1000, unit: UnitLength.kilometers)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))))
    }

    /// 風速：m/s → km/h（規劃書單位）。
    static func wind(_ ms: Double?) -> String {
        guard let ms else { return "—" }
        return "\(Int((ms * 3.6).rounded())) km/h"
    }

    /// 風向（度）→ 八方位。
    static func compass(_ deg: Double?) -> String? {
        guard let deg else { return nil }
        let names = ["北", "東北", "東", "東南", "南", "西南", "西", "西北"]
        return names[Int(((deg.truncatingRemainder(dividingBy: 360) + 22.5) / 45).rounded(.down)) % 8] + "風"
    }
}
