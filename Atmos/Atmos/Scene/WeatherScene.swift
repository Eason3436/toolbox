import AtmosCore
import SwiftUI

/// 背景場景要的天氣狀態（全部來自真實資料：天氣狀況、日夜、太陽仰角、雲量、短時降雨的雨強、風）。
struct SceneState: Equatable {
    var condition: Condition = .partlyCloudy
    var isDay = true
    /// 太陽仰角（度）；日出日落前後（−6…+8°）天空加暖色。
    var sunElevation: Double = 40
    /// 0…1
    var cloudCover: Double = 0.4
    /// 目前雨強 mm/h（雷達估計）；沒有就看天氣狀況。
    var rainRate: Double = 0
    /// 風從哪裡來（度）與風速 km/h：雨絲傾斜。
    var windDirection: Double?
    var windSpeed: Double = 0

    enum Look: Equatable { case clear, partly, cloudy, overcast, rain, storm, fog }

    var look: Look {
        switch condition {
        case .clear: return cloudCover > 0.6 ? .partly : .clear
        case .mostlyClear, .partlyCloudy: return .partly
        case .cloudy: return .cloudy
        case .overcast: return .overcast
        case .fog: return .fog
        case .thunderstorm: return .storm
        case .drizzle, .lightRain, .rain, .heavyRain, .showers, .snow: return .rain
        }
    }

    /// 畫面上雨的強度 0…1（看雨強；沒有雷達時看天氣狀況）。
    var rainAmount: Double {
        if rainRate >= 0.5 { return min(1, log1p(rainRate) / log1p(40)) }
        switch condition {
        case .drizzle: return 0.12
        case .lightRain, .showers: return 0.25
        case .rain: return 0.45
        case .heavyRain, .thunderstorm: return 0.75
        default: return 0
        }
    }

    /// 日出、日落的暖色程度 0…1。
    var golden: Double {
        guard sunElevation > -6, sunElevation < 8 else { return 0 }
        return 1 - abs(sunElevation - 1) / 7
    }
}

/// 天空的顏色（上、中、下）與卡片底色。
struct SkyPalette: Equatable {
    var top: Color
    var middle: Color
    var bottom: Color
    var cardTint: Color

    static func make(_ s: SceneState) -> SkyPalette {
        func rgb(_ hex: UInt32) -> Color {
            Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        }
        let p: (UInt32, UInt32, UInt32)
        switch (s.look, s.isDay) {
        case (.clear, true): p = (0x2D74CF, 0x4C93E0, 0x86BEF0)
        case (.partly, true): p = (0x3D6EA8, 0x5A8CC2, 0x93B8DB)
        case (.cloudy, true): p = (0x4F6886, 0x6B839E, 0x9AADC0)
        case (.overcast, true): p = (0x535C68, 0x6B747F, 0x8F979F)
        case (.rain, true): p = (0x37414F, 0x4B5664, 0x6C7782)
        case (.storm, true): p = (0x262A33, 0x363B46, 0x515866)
        case (.fog, true): p = (0x6F7882, 0x8C949C, 0xADB3B9)
        case (.clear, false): p = (0x070E26, 0x10204A, 0x23376A)
        case (.partly, false): p = (0x0B142C, 0x172647, 0x2B3C62)
        case (.cloudy, false): p = (0x10172A, 0x1E2840, 0x2F3B55)
        case (.overcast, false): p = (0x13161D, 0x1F242D, 0x30363F)
        case (.rain, false): p = (0x0C1018, 0x171D28, 0x272F3C)
        case (.storm, false): p = (0x08090E, 0x12151C, 0x20242E)
        case (.fog, false): p = (0x181B21, 0x262A31, 0x3A3F47)
        }
        var top = rgb(p.0), mid = rgb(p.1), bottom = rgb(p.2)
        let g = s.golden * (s.look == .clear || s.look == .partly ? 1 : 0.45)
        if g > 0 {
            top = top.mix(with: rgb(0x3B3F8F), by: 0.35 * g)
            mid = mid.mix(with: rgb(0xC0708A), by: 0.4 * g)
            bottom = bottom.mix(with: rgb(0xF4A261), by: 0.6 * g)
        }
        return SkyPalette(top: top, middle: mid, bottom: bottom, cardTint: top.mix(with: .black, by: 0.38))
    }
}

/// 動態天空。效能規則：
/// - 每秒最多 30 張，只畫幾十個雲團與最多約 260 條雨絲，不用模糊濾鏡。
/// - 減少動態效果、低耗電模式、設定關閉「動態背景」、App 不在前景時：停在一張靜態畫面。
/// - 閃電是緩慢、低亮度的亮一下（不是頻閃），減少動態效果時不畫。
struct WeatherSceneView: View {
    var state: SceneState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @AppStorage("scene.effects") private var effects = true
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private var animates: Bool { effects && !reduceMotion && !lowPower && phase == .active }

    var body: some View {
        let palette = SkyPalette.make(state)
        ZStack {
            LinearGradient(stops: [.init(color: palette.top, location: 0), .init(color: palette.middle, location: 0.55),
                                   .init(color: palette.bottom, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animates)) { tl in
                Canvas(rendersAsynchronously: true) { ctx, size in
                    let t = animates ? tl.date.timeIntervalSinceReferenceDate : 1000
                    SceneRenderer.draw(&ctx, size: size, t: t, state: state, flashes: animates)
                }
            }
        }
        .animation(Motion.scene, value: state)
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}

enum SceneRenderer {
    /// 固定的偽亂數（同一個 i 永遠同一個值），畫面每一格才不會跳。
    static func rand(_ i: Int, _ salt: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: i &* 73_856_093 ^ salt &* 19_349_663)
        x ^= x >> 33; x = x &* 0xff51afd7ed558ccd; x ^= x >> 33; x = x &* 0xc4ceb9fe1a85ec53; x ^= x >> 33
        return Double(x % 10_000) / 10_000
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double, state s: SceneState, flashes: Bool) {
        let w = size.width, h = size.height
        let look = s.look

        // 太陽光暈（白天、雲不多）
        if s.isDay, s.sunElevation > -2, look == .clear || look == .partly {
            let x = w * 0.78, y = h * (0.02 + max(0, 0.18 - s.sunElevation / 300))
            let r = w * 0.9
            let warm = s.golden
            let glow = Color(red: 1, green: 0.95 - 0.2 * warm, blue: 0.8 - 0.4 * warm)
            ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                     with: .radialGradient(Gradient(colors: [glow.opacity(0.55), glow.opacity(0.12), .clear]),
                                           center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
        }

        // 星星（晴朗或少雲的夜晚）
        if !s.isDay, look == .clear || look == .partly {
            let count = look == .clear ? 90 : 45
            for i in 0..<count {
                let x = rand(i, 1) * w, y = rand(i, 2) * h * 0.6
                let tw = 0.55 + 0.45 * sin(t * (0.6 + rand(i, 3) * 1.4) + rand(i, 4) * 6.28)
                let r = 0.6 + rand(i, 5) * 1.1
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .color(.white.opacity(0.25 + 0.55 * tw * (1 - y / (h * 0.6)))))
            }
        }

        // 雲：三層，越近越大越快；雲量決定數量
        let cover: Double = {
            switch look {
            case .clear: return min(s.cloudCover, 0.25)
            case .partly: return max(0.3, min(s.cloudCover, 0.6))
            case .cloudy: return 0.75
            case .overcast, .rain, .storm: return 1
            case .fog: return 0.5
            }
        }()
        let cloudBase: Color = {
            switch (look, s.isDay) {
            case (.clear, true), (.partly, true): return Color(white: 1)
            case (.cloudy, true): return Color(white: 0.92)
            case (_, true): return Color(red: 0.62, green: 0.66, blue: 0.72)
            case (_, false): return Color(red: 0.42, green: 0.46, blue: 0.55)
            }
        }()
        let layers: [(count: Int, size: Double, speed: Double, alpha: Double, yRange: ClosedRange<Double>)] = [
            (Int(10 * cover), 0.9, 4, 0.18, 0.0...0.35),
            (Int(8 * cover), 1.2, 7, 0.22, 0.05...0.5),
            (Int(6 * cover), 1.6, 11, 0.26, 0.1...0.6),
        ]
        let drift = (s.windSpeed > 0 ? min(2.5, 0.6 + s.windSpeed / 20) : 1)
        for (li, layer) in layers.enumerated() {
            for i in 0..<layer.count {
                let seed = li * 100 + i
                let cw = w * (0.45 + rand(seed, 7) * 0.4) * layer.size
                let span = w + cw * 2
                let x = (rand(seed, 8) * span + t * layer.speed * drift).truncatingRemainder(dividingBy: span) - cw
                let y = h * (layer.yRange.lowerBound + rand(seed, 9) * (layer.yRange.upperBound - layer.yRange.lowerBound))
                drawCloud(&ctx, at: CGPoint(x: x, y: y), width: cw, color: cloudBase, alpha: layer.alpha * (look == .clear ? 0.7 : 1), seed: seed)
            }
        }

        // 霧：慢慢飄的水平帶
        if look == .fog {
            for i in 0..<4 {
                let y = h * (0.35 + Double(i) * 0.15)
                let x = sin(t / 20 + Double(i)) * w * 0.1
                ctx.fill(Path(CGRect(x: x - w * 0.2, y: y, width: w * 1.4, height: h * 0.12)),
                         with: .linearGradient(Gradient(colors: [.clear, .white.opacity(0.12), .clear]),
                                               startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: 0, y: y + h * 0.12)))
            }
        }

        // 雨絲
        let amount = s.rainAmount
        if amount > 0 {
            let count = Int(40 + 220 * amount)
            let len = 14 + 26 * amount
            let speed = 700 + 900 * amount
            // 風從北邊來 → 雨往南（畫面上往下）；只取東西分量讓雨斜一點
            let windX = s.windDirection.map { -sin($0 * .pi / 180) } ?? 0
            let slant = windX * min(0.35, s.windSpeed / 80) + 0.06
            for i in 0..<count {
                let depth = 0.5 + rand(i, 11) * 0.5
                let x0 = rand(i, 12) * (w + 80) - 40
                let total = h + len * 2
                let y = (rand(i, 13) * total + t * speed * depth).truncatingRemainder(dividingBy: total) - len
                let x = x0 + slant * y
                var p = Path()
                p.move(to: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: x + slant * len * depth, y: y + len * depth))
                ctx.stroke(p, with: .color(.white.opacity(0.12 + 0.22 * depth * (0.5 + amount / 2))),
                           style: StrokeStyle(lineWidth: 0.8 + depth * 0.7, lineCap: .round))
            }
        }

        // 雷雨：偶爾、緩慢地亮一下
        if look == .storm, flashes {
            let period = 11.0
            let phase = t.truncatingRemainder(dividingBy: period)
            if phase < 0.9 {
                let k = phase < 0.15 ? phase / 0.15 : max(0, 1 - (phase - 0.15) / 0.75)
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.14 * k)))
            }
        }
    }

    private static func drawCloud(_ ctx: inout GraphicsContext, at p: CGPoint, width: Double, color: Color, alpha: Double, seed: Int) {
        // 5 個重疊的柔邊橢圓（放射漸層，不用模糊）
        for k in 0..<5 {
            let dx = (Double(k) - 2) * width * 0.18 + (rand(seed, 20 + k) - 0.5) * width * 0.1
            let dy = (rand(seed, 30 + k) - 0.5) * width * 0.12 - (k == 2 ? width * 0.06 : 0)
            let r = width * (0.22 + rand(seed, 40 + k) * 0.14)
            let c = CGPoint(x: p.x + dx, y: p.y + dy)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r * 0.62, width: r * 2, height: r * 1.24)),
                     with: .radialGradient(Gradient(colors: [color.opacity(alpha), color.opacity(alpha * 0.5), color.opacity(0)]),
                                           center: c, startRadius: 0, endRadius: r))
        }
    }
}

#Preview("雨天") {
    WeatherSceneView(state: SceneState(condition: .heavyRain, isDay: true, sunElevation: 30, cloudCover: 1, rainRate: 12,
                                       windDirection: 45, windSpeed: 20))
}

#Preview("晴朗夜晚") {
    WeatherSceneView(state: SceneState(condition: .clear, isDay: false, sunElevation: -40, cloudCover: 0.1))
}
