import AtmosCore
import SwiftUI

/// 逐時預報：天氣／降雨機率／雨量／風 四種模式，同一組欄位換內容（Motion.chartMorph）。
/// 日出、日落插在對應的兩個小時之間。CWA 的降雨機率是 3 小時一段，畫成一段一段。
struct HourlyCard: View {
    var report: WeatherReport
    var onOpen: () -> Void

    enum Mode: String, CaseIterable, Identifiable {
        case weather, pop, amount, wind
        var id: String { rawValue }
        var title: String {
            switch self {
            case .weather: "天氣"
            case .pop: "降雨機率"
            case .amount: "雨量"
            case .wind: "風"
            }
        }
    }

    @AppStorage("hourly.mode") private var mode: Mode = .weather
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Column: Identifiable {
        case hour(HourPoint, isNow: Bool)
        case sunrise(Date), sunset(Date)
        var id: Double {
            switch self {
            case .hour(let p, _): p.time.timeIntervalSince1970
            case .sunrise(let d): d.timeIntervalSince1970 + 0.5
            case .sunset(let d): d.timeIntervalSince1970 + 0.25
            }
        }
    }

    var body: some View {
        let hours = report.nextHours(25)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardHeader(title: "逐時預報", systemImage: "clock")
                Picker("模式", selection: $mode.animation(Motion.chartMorph)) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(AtmosColor.primaryText)
                .fixedSize()
            }

            if hours.isEmpty {
                Text("沒有逐時預報").font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(columns(hours)) { c in column(c, hours: hours) }
                    }
                }
                .scrollIndicators(.hidden)
                .sensoryFeedback(.selection, trigger: mode)
            }

            footnote
        }
        .atmosCard()
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityAction(named: "打開詳細", onOpen)
    }

    @ViewBuilder
    private var footnote: some View {
        if let h = report.hourly {
            let pop = h.popResolutionHours > 1 && mode == .pop ? "降雨機率是中央氣象署每 \(h.popResolutionHours) 小時一個時段。" : ""
            Text(pop + "預報：" + h.source.shortLabel)
                .font(.caption)
                .foregroundStyle(AtmosColor.tertiaryText)
        }
    }

    private func columns(_ hours: [HourPoint]) -> [Column] {
        var out: [Column] = []
        let suns = sunEvents(from: hours.first?.time, to: hours.last?.time)
        for (i, p) in hours.enumerated() {
            out.append(.hour(p, isNow: i == 0))
            let end = p.time.addingTimeInterval(3600)
            for e in suns where e.0 > p.time && e.0 <= end {
                out.append(e.1 ? .sunrise(e.0) : .sunset(e.0))
            }
        }
        return out
    }

    /// (時間, 是日出)
    private func sunEvents(from: Date?, to: Date?) -> [(Date, Bool)] {
        guard let from, let to else { return [] }
        var out: [(Date, Bool)] = []
        var day = Fmt.taipeiCalendar.startOfDay(for: from)
        while day <= to {
            if let t = Sun.times(on: day.addingTimeInterval(12 * 3600), at: report.coordinate) {
                out.append((t.sunrise, true))
                out.append((t.sunset, false))
            }
            day = day.addingTimeInterval(86400)
        }
        return out.filter { $0.0 > from && $0.0 <= to }
    }

    @ViewBuilder
    private func column(_ c: Column, hours: [HourPoint]) -> some View {
        switch c {
        case .hour(let p, let isNow):
            VStack(spacing: 8) {
                Text(isNow ? "現在" : Fmt.hour(p.time))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(isNow ? AtmosColor.primaryText : AtmosColor.secondaryText)
                cell(p, hours: hours)
                    .frame(height: 64)
                    .transition(.opacity)
                    .id(mode)
            }
            .frame(width: 54)
            .accessibilityElement(children: .combine)
        case .sunrise(let d), .sunset(let d):
            let up: Bool = { if case .sunrise = c { return true }; return false }()
            VStack(spacing: 8) {
                Text(Fmt.time(d)).font(.footnote.weight(.semibold)).foregroundStyle(AtmosColor.secondaryText)
                VStack(spacing: 6) {
                    Image(systemName: up ? "sunrise.fill" : "sunset.fill")
                        .symbolRenderingMode(.multicolor)
                        .font(.title3)
                    Text(up ? "日出" : "日落").font(.subheadline.weight(.medium))
                }
                .frame(height: 64)
            }
            .frame(width: 60)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func cell(_ p: HourPoint, hours: [HourPoint]) -> some View {
        switch mode {
        case .weather:
            VStack(spacing: 6) {
                Image(systemName: (p.condition ?? .cloudy).symbol(daytime: p.isDay ?? Sun.isDaytime(p.time, at: report.coordinate)))
                    .symbolRenderingMode(.multicolor)
                    .font(.title3)
                    .frame(height: 26)
                if let pop = p.precipitationProbability, pop >= 30, p.popSpan == nil || p.popSpan?.start == p.time {
                    Text(Fmt.percent(pop)).font(.caption2.weight(.semibold)).foregroundStyle(AtmosColor.probability)
                }
                Text(Fmt.temp(p.temperature)).font(.headline.monospacedDigit())
            }
        case .pop:
            popCell(p)
        case .amount:
            VStack(spacing: 4) {
                Spacer(minLength: 0)
                let mm = p.precipitation ?? 0
                Capsule().fill(AtmosColor.rain)
                    .frame(width: 8, height: max(2, CGFloat(min(1, mm / 10)) * 40))
                    .opacity(p.precipitation == nil ? 0 : 1)
                Text(p.precipitation.map { Fmt.number($0) } ?? "—").font(.caption.weight(.semibold).monospacedDigit())
            }
        case .wind:
            VStack(spacing: 6) {
                if let d = p.windDirection {
                    // 箭頭指向風吹去的方向（風向是吹來的方向）
                    Image(systemName: "location.north.fill")
                        .rotationEffect(.degrees(d + 180))
                        .font(.body)
                } else {
                    Text("—")
                }
                Text(p.windSpeed.map { "\(Int($0.rounded()))" } ?? "—").font(.headline.monospacedDigit())
                Text("km/h").font(.caption2).foregroundStyle(AtmosColor.tertiaryText)
            }
        }
    }

    /// 3 小時一段的機率：時段第一個小時寫數字，整段畫一條連起來的底線。
    private func popCell(_ p: HourPoint) -> some View {
        let v = p.precipitationProbability
        let showsValue = p.popSpan == nil || p.popSpan?.start == p.time
        let isEnd = p.popSpan.map { $0.end.timeIntervalSince(p.time) <= 3600 } ?? true
        return VStack(spacing: 6) {
            Spacer(minLength: 0)
            ZStack(alignment: .bottom) {
                Capsule().fill(AtmosColor.hairline).frame(width: 8, height: 36)
                Capsule().fill(AtmosColor.probability).frame(width: 8, height: max(2, CGFloat((v ?? 0) / 100) * 36))
            }
            .opacity(v == nil ? 0.3 : 1)
            Text(showsValue ? Fmt.percent(v) : " ")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(AtmosColor.probability)
            if p.popSpan != nil {
                Rectangle().fill(AtmosColor.probability.opacity(0.5))
                    .frame(height: 2)
                    .padding(.leading, showsValue ? 8 : 0)
                    .padding(.trailing, isEnd ? 8 : 0)
            }
        }
    }
}
