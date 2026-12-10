import AtmosCore
import SwiftUI

/// 一週預報：每一天的高低溫區間條用同一個刻度（整週最低到最高），今天的條上有一個「現在」的點。
struct WeekCard: View {
    var report: WeatherReport
    var onOpen: (Date) -> Void

    var body: some View {
        let days = Array(report.days.prefix(10))
        let lows = days.compactMap(\.low), highs = days.compactMap(\.high)
        let lo = (lows.min() ?? 0).rounded(.down), hi = max((highs.max() ?? 1).rounded(.up), lo + 1)
        VStack(alignment: .leading, spacing: 4) {
            CardHeader(title: "\(days.count) 天預報", systemImage: "calendar",
                       trailing: days.first.map { $0.source.shortLabel })
                .padding(.bottom, 4)
            if days.isEmpty {
                Text("沒有一週預報").font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
            }
            ForEach(Array(days.enumerated()), id: \.element.id) { i, d in
                if i > 0 { Divider().overlay(AtmosColor.hairline) }
                Button { onOpen(d.date) } label: {
                    row(d, isToday: i == 0 && Fmt.taipeiCalendar.isDate(d.date, inSameDayAs: report.generatedAt), lo: lo, hi: hi)
                }
                .buttonStyle(PressableStyle())
            }
        }
        .atmosCard()
    }

    private func row(_ d: DayForecast, isToday: Bool, lo: Double, hi: Double) -> some View {
        HStack(spacing: 10) {
            Text(isToday ? "今天" : Fmt.weekday(d.date))
                .font(.headline)
                .frame(width: 44, alignment: .leading)
            VStack(spacing: 0) {
                Image(systemName: (d.condition ?? .cloudy).symbol(daytime: true))
                    .symbolRenderingMode(.multicolor)
                    .font(.title3)
                if let p = d.precipitationProbability, p >= 20 {
                    Text(Fmt.percent(p)).font(.caption2.weight(.bold)).foregroundStyle(AtmosColor.probability)
                }
            }
            .frame(width: 36, height: 40)
            Text(Fmt.temp(d.low))
                .font(.headline.monospacedDigit())
                .foregroundStyle(AtmosColor.secondaryText)
                .frame(width: 38, alignment: .trailing)
            RangeBar(low: d.low, high: d.high, scaleLow: lo, scaleHigh: hi,
                     current: isToday ? report.now.temperature?.value : nil)
                .frame(height: 6)
            Text(Fmt.temp(d.high))
                .font(.headline.monospacedDigit())
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(isToday ? "今天" : Fmt.day(d.date))，\(d.condition?.label ?? "")，最低 \(Fmt.temp(d.low))，最高 \(Fmt.temp(d.high))\(d.precipitationProbability.map { "，降雨機率 \(Fmt.percent($0))" } ?? "")")
    }
}

/// 高低溫區間條。顏色是這段溫度的色帶。
struct RangeBar: View {
    var low: Double?
    var high: Double?
    var scaleLow: Double
    var scaleHigh: Double
    var current: Double?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let span = max(scaleHigh - scaleLow, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.22))
                if let low, let high {
                    let x0 = CGFloat((low - scaleLow) / span) * w
                    let x1 = CGFloat((high - scaleLow) / span) * w
                    Capsule()
                        .fill(LinearGradient(colors: [AtmosColor.temperature(low), AtmosColor.temperature(high)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(6, x1 - x0))
                        .offset(x: x0)
                }
                if let current {
                    let x = CGFloat((min(max(current, scaleLow), scaleHigh) - scaleLow) / span) * w
                    Circle()
                        .fill(.white)
                        .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1.5))
                        .frame(width: 8, height: 8)
                        .offset(x: x - 4)
                }
            }
        }
    }
}
