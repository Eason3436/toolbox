import AtmosCore
import SwiftUI

/// 一小時降雨。
/// - 雷達外延（10 分鐘一段）：長條＋Wake 時間軸，拖曳讀出那一段的估計雨強。
/// - 只有 CWA 1 小時預報：只寫累積量，不畫逐分鐘。
/// - 沒資料／過舊：照實寫，不說「不會下雨」。
struct NowcastCard: View {
    var report: WeatherReport
    var compact: Bool
    var onRadar: () -> Void

    /// 36 個刻度對應整個小時；一段 10 分鐘＝6 個刻度（刻度只是互動，不是逐分鐘資料）。
    private static let ticks = 36
    @State private var tick = 0
    @State private var scrubbing = false

    private var forecast: RainForecast? { report.rain?.forecast }
    private var now: Date { report.isDemo ? report.generatedAt : Date() }

    var body: some View {
        if let f = forecast {
            let s = RainSummary.make(f, now: now)
            if compact { compactBody(f, s) } else { fullBody(f, s) }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                CardHeader(title: "一小時降雨", systemImage: "cloud.rain")
                Text("沒有降雨資料").font(.title3.weight(.semibold))
                Text("連不上中央氣象署，不能判斷接下來會不會下雨。").font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
            }
            .atmosCard()
        }
    }

    // MARK: - 精簡（沒雨）

    private func compactBody(_ f: RainForecast, _ s: RainSummary) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon(f.state))
                .font(.title3)
                .foregroundStyle(f.state == .unknown || f.state == .stale ? AtmosColor.advisory : AtmosColor.rainLight)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.headline).font(.headline)
                Text(s.detail).font(.caption).foregroundStyle(AtmosColor.secondaryText).lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(AtmosColor.tertiaryText)
        }
        .atmosCard(padding: 14)
        .accessibilityElement(children: .combine)
    }

    // MARK: - 完整（快下雨、正在下）

    private func fullBody(_ f: RainForecast, _ s: RainSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: "一小時降雨", systemImage: "cloud.rain",
                       trailing: f.sources.contains(.radarExtrapolation) ? "雷達 \(Fmt.time(f.issuedAt))" : nil)

            VStack(alignment: .leading, spacing: 4) {
                Text(scrubbing ? readout(f) : s.headline)
                    .font(.title2.weight(.semibold))
                    .contentTransition(.opacity)
                    .animation(Motion.numeric, value: tick)
                Text(s.detail).font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
            }

            if f.resolutionMinutes == 10, !f.segments.isEmpty {
                bars(f)
                    .frame(height: 64)
                    .accessibilityHidden(true)
                WakeTimeline(count: Self.ticks, selection: $tick,
                             tint: { _ in AtmosColor.rainLight },
                             labels: [0: "現在", Self.ticks / 2: "+30 分", Self.ticks - 1: "+60 分"],
                             describe: { readout(f, tick: $0) },
                             accessibilityLabel: "接下來一小時的時間",
                             restHeight: 14, maxTickWidth: 2.5,
                             group: { segmentIndex(f, tick: $0) },
                             onScrubbing: { scrubbing = $0 })
                Label("雨強是 App 用雷達回波換算的估計，分級（小雨／中雨／大雨／豪大雨）是 App 自訂，不是中央氣象署的特報定義。",
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(AtmosColor.tertiaryText)
            } else if let acc = f.cwaAccumulation1h {
                Text("未來 1 小時累積約 \(Fmt.mm(acc))（中央氣象署 1 小時預報，沒有逐分鐘資料）")
                    .font(AtmosFont.secondary)
            }

            Button(action: onRadar) {
                Label("看雷達", systemImage: "map").font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.glass)
        }
        .atmosCard(emphasis: AtmosColor.rain)
        .onAppear { tick = 0 }
    }

    /// 每 10 分鐘一根，高度用雨強的對數（小雨也看得到，豪雨不會爆框）；虛框表示這段沒有資料。
    private func bars(_ f: RainForecast) -> some View {
        GeometryReader { geo in
            let n = f.segments.count
            let w = geo.size.width / CGFloat(n)
            let sel = segmentIndex(f, tick: tick)
            ZStack(alignment: .bottomLeading) {
                ForEach(0..<n, id: \.self) { i in
                    let seg = f.segments[i]
                    let h = barHeight(seg.rate, max: geo.size.height)
                    Group {
                        if seg.rate == nil {
                            RoundedRectangle(cornerRadius: 4).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .foregroundStyle(AtmosColor.tertiaryText)
                                .frame(height: geo.size.height * 0.5)
                        } else {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(color(seg.intensity).opacity(i == sel ? 1 : 0.7))
                                .frame(height: max(2, h))
                        }
                    }
                    .frame(width: w - 4)
                    .offset(x: CGFloat(i) * w + 2)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
        }
    }

    private func barHeight(_ rate: Double?, max h: CGFloat) -> CGFloat {
        guard let r = rate, r >= RainIntensity.threshold else { return 2 }
        // 0.5 → 10%、50 mm/h → 100%
        let k = (log10(r) - log10(0.5)) / (log10(50) - log10(0.5))
        return h * CGFloat(min(1, max(0.1, k)))
    }

    private func color(_ i: RainIntensity?) -> Color {
        switch i ?? .none {
        case .none: AtmosColor.tertiaryText
        case .light: AtmosColor.rainLight
        case .moderate: AtmosColor.rain
        case .heavy: AtmosColor.rainDeep
        case .violent: Color(red: 0.62, green: 0.4, blue: 1)
        }
    }

    private func segmentIndex(_ f: RainForecast, tick: Int) -> Int {
        let n = max(1, f.segments.count)
        return min(n - 1, tick * n / Self.ticks)
    }

    private func readout(_ f: RainForecast) -> String { readout(f, tick: tick) }

    private func readout(_ f: RainForecast, tick: Int) -> String {
        guard !f.segments.isEmpty else { return "" }
        let seg = f.segments[segmentIndex(f, tick: tick)]
        let span = "\(Fmt.time(seg.start))–\(Fmt.time(seg.end))"
        guard let r = seg.rate else { return "\(span) 沒有資料" }
        if r < RainIntensity.threshold { return "\(span) 無雨" }
        return "\(span) 約 \(Fmt.number(r)) mm/h · \(RainIntensity(rate: r).label)"
    }

    private func icon(_ s: RainState) -> String {
        switch s {
        case .dry, .ended: "cloud.sun"
        case .unknown, .stale: "exclamationmark.icloud"
        default: "cloud.rain"
        }
    }
}
