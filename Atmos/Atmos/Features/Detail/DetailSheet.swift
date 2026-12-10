import AtmosCore
import Charts
import SwiftUI

/// 每一項數值的詳細頁：上方選單切換項目、日期列、一天的曲線、Wake 時間軸逐時讀值、說明、資料來源。
struct DetailSheet: View {
    var report: WeatherReport
    @State private var metric: Metric
    @State private var day: Date
    @State private var hourIndex = 0
    @State private var showsHour = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.sceneTint) private var tint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(report: WeatherReport, metric: Metric, day: Date? = nil) {
        self.report = report
        _metric = State(initialValue: metric)
        _day = State(initialValue: Fmt.taipeiCalendar.startOfDay(for: day ?? report.generatedAt))
    }

    private var cal: Calendar { Fmt.taipeiCalendar }
    private var isToday: Bool { cal.isDate(day, inSameDayAs: report.generatedAt) }

    private var days: [Date] {
        let today = cal.startOfDay(for: report.generatedAt)
        let list = report.days.map { cal.startOfDay(for: $0.date) }.filter { $0 >= today }
        return list.isEmpty ? [today] : Array(list.prefix(10))
    }

    private var points: [HourPoint] { report.hourly?.points(on: day, calendar: cal) ?? [] }
    private var dayForecast: DayForecast? { report.days.first { cal.isDate($0.date, inSameDayAs: day) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    if metric != .airQuality {
                        DayStrip(days: days, selection: $day)
                    }
                    switch metric {
                    case .airQuality: AirQualityDetail(report: report)
                    case .sun: SunDetail(report: report, day: day)
                    default: hourlySection
                    }
                    infoSection
                }
                .padding(.horizontal, Spacing.page)
                .padding(.bottom, 32)
                .animation(Motion.layout(reduceMotion: reduceMotion), value: metric)
            }
            .scrollIndicators(.hidden)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { metricMenu }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("關閉")
                }
            }
        }
        .foregroundStyle(AtmosColor.primaryText)
        .presentationBackground { ZStack { Color.black; tint.opacity(0.55) } }
        .preferredColorScheme(.dark)
        .onAppear(perform: resetHour)
        .onChange(of: day) { resetHour() }
        .onChange(of: metric) { Haptics.selection() }
    }

    private var metricMenu: some View {
        Menu {
            Picker("項目", selection: $metric) {
                ForEach(Metric.allCases) { m in Label(m.title, systemImage: m.systemImage).tag(m) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: metric.systemImage)
                Text(metric.title).font(.headline)
                Image(systemName: "chevron.down").font(.caption.weight(.bold))
            }
            .foregroundStyle(AtmosColor.primaryText)
        }
        .accessibilityLabel("項目：\(metric.title)")
    }

    private func resetHour() {
        let pts = points
        if isToday, let i = pts.lastIndex(where: { $0.time <= report.generatedAt }) {
            hourIndex = i
            showsHour = true
        } else {
            hourIndex = min(12, max(0, pts.count - 1))
            showsHour = false
        }
    }

    // MARK: - 逐時

    @ViewBuilder
    private var hourlySection: some View {
        let pts = points
        VStack(alignment: .leading, spacing: 4) {
            if showsHour, pts.indices.contains(hourIndex) {
                hourReadout(pts[hourIndex])
            } else {
                daySummary
            }
        }
        .frame(minHeight: 64, alignment: .topLeading)
        .accessibilityElement(children: .combine)

        if pts.isEmpty {
            Text("這一天沒有逐時資料").font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                MetricChart(metric: metric, points: pts, selected: showsHour ? pts[min(hourIndex, pts.count - 1)].time : nil,
                            now: isToday ? report.generatedAt : nil)
                    .frame(height: 210)
                if metric == .precipitation {
                    PopChart(points: pts).frame(height: 70)
                }
                WakeTimeline(count: pts.count, selection: $hourIndex,
                             tint: { _ in .white },
                             labels: hourLabels(pts),
                             describe: { i in pts.indices.contains(i) ? describe(pts[i]) : "" },
                             accessibilityLabel: "\(metric.title)的時間",
                             restHeight: 16,
                             onScrubbing: { if $0 { showsHour = true } })
                legend
            }
            .atmosCard()
        }
    }

    private func hourLabels(_ pts: [HourPoint]) -> [Int: String] {
        var out: [Int: String] = [:]
        for (i, p) in pts.enumerated() where cal.component(.hour, from: p.time) % 6 == 0 {
            out[i] = Fmt.hour(p.time)
        }
        return out
    }

    private func hourReadout(_ p: HourPoint) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(p.time.formatted(Date.FormatStyle.dateTime.month().day().hour().taipei))
                .font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(metric.value(p).map(metric.format) ?? "—")
                    .font(AtmosFont.metricLarge)
                    .contentTransition(.numericText())
                if let s = metric.secondary(p), let name = metric.secondaryName {
                    Text("\(name) \(metric.format(s))").font(.headline).foregroundStyle(AtmosColor.secondaryText)
                }
            }
            Text(extra(p)).font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
        }
    }

    private func describe(_ p: HourPoint) -> String {
        "\(Fmt.hour(p.time))，\(metric.primaryName) \(metric.value(p).map(metric.format) ?? "沒有資料")"
    }

    /// 選到的那一小時的補充。
    private func extra(_ p: HourPoint) -> String {
        switch metric {
        case .conditions: return p.condition?.label ?? ""
        case .precipitation:
            guard let pop = p.precipitationProbability else { return "" }
            if let span = p.popSpan {
                return "降雨機率 \(Fmt.percent(pop))（\(Fmt.hour(span.start))–\(Fmt.hour(span.end)) 這 3 小時）"
            }
            return "降雨機率 \(Fmt.percent(pop))"
        case .wind: return Fmt.compass(p.windDirection) ?? ""
        case .uv: return p.uvIndex.map { UVCategory(index: $0).label } ?? ""
        case .humidity: return p.dewPoint.map { "露點 \(Fmt.temp($0))" } ?? ""
        default: return ""
        }
    }

    @ViewBuilder
    private var daySummary: some View {
        let pts = points
        let values = pts.compactMap { metric.value($0) }
        Text(isToday ? "今天" : Fmt.day(day)).font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
        switch metric {
        case .conditions:
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(Fmt.temp(dayForecast?.high ?? values.max())) / \(Fmt.temp(dayForecast?.low ?? values.min()))")
                    .font(AtmosFont.metricLarge)
                if let c = dayForecast?.condition { Text(c.label).font(.headline) }
            }
        case .precipitation:
            let sum = dayForecast?.precipitationSum ?? (values.isEmpty ? nil : values.reduce(0, +))
            Text(Fmt.mm(sum)).font(AtmosFont.metricLarge)
            if let p = dayForecast?.precipitationProbability {
                Text("降雨機率 \(Fmt.percent(p))").font(.headline).foregroundStyle(AtmosColor.secondaryText)
            }
        default:
            if let lo = values.min(), let hi = values.max() {
                Text(lo == hi ? metric.format(lo) : "\(metric.format(lo)) – \(metric.format(hi))")
                    .font(AtmosFont.metric)
            } else {
                Text("—").font(AtmosFont.metricLarge)
            }
        }
    }

    @ViewBuilder
    private var legend: some View {
        HStack(spacing: 14) {
            Label(metric.primaryName, systemImage: "line.diagonal")
            if let s = metric.secondaryName {
                Label(s, systemImage: "line.diagonal").opacity(0.6)
            }
            Spacer()
        }
        .font(.caption)
        .foregroundStyle(AtmosColor.tertiaryText)
    }

    // MARK: - 說明、來源

    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("關於\(metric.title)").font(.headline)
                Text(metric.explanation).font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
            }
            .atmosCard()

            VStack(alignment: .leading, spacing: 6) {
                Text("資料來源").font(.headline)
                ForEach(sources, id: \.self) { s in
                    Text(s).font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
                }
            }
            .atmosCard()
        }
    }

    private var sources: [String] {
        var out: [String] = []
        let n = report.now
        func add(_ name: String, _ s: Provenance?) {
            guard let s else { return }
            out.append("現在的\(name)：\(s.shortLabel)")
        }
        switch metric {
        case .conditions: add("氣溫", n.temperature?.source); add("天氣", n.condition?.source)
        case .precipitation: add("今天雨量", n.rainToday?.source)
        case .wind: add("風速", n.windSpeed?.source)
        case .uv: add("紫外線", n.uvIndex?.source)
        case .humidity: add("濕度", n.humidity?.source); add("露點", n.dewPoint?.source)
        case .feelsLike: add("體感溫度", n.apparentTemperature?.source)
        case .pressure: add("測站氣壓", n.stationPressure?.source); add("海平面氣壓", n.seaLevelPressure?.source)
        case .visibility: add("能見度", n.visibility?.source)
        case .airQuality: out.append("環境部 空氣品質指標（aqx_p_432）")
        case .sun: out.append("App 依座標計算（NOAA 太陽位置公式）")
        }
        if metric.hasHourly, let h = report.hourly {
            out.append("逐時預報：\(h.source.shortLabel)")
            if let s = h.supplement { out.append("補充：\(s.shortLabel)") }
            if metric == .precipitation, h.popResolutionHours > 1 {
                out.append("降雨機率：中央氣象署每 \(h.popResolutionHours) 小時一個時段")
            }
        }
        if report.openMeteo != nil && metric.hasHourly { out.append("Open-Meteo 資料以 CC BY 4.0 授權") }
        return out
    }
}

/// 日期列。
struct DayStrip: View {
    var days: [Date]
    @Binding var selection: Date

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { d in
                let on = Fmt.taipeiCalendar.isDate(d, inSameDayAs: selection)
                Button {
                    selection = d
                    Haptics.selection()
                } label: {
                    VStack(spacing: 4) {
                        Text(d.formatted(Date.FormatStyle.dateTime.weekday(.narrow).taipei))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AtmosColor.secondaryText)
                        Text("\(Fmt.taipeiCalendar.component(.day, from: d))")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(on ? Color.white : .clear))
                            .foregroundStyle(on ? Color.black : AtmosColor.primaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Fmt.day(d))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .animation(Motion.press, value: selection)
    }
}

/// 一天的曲線（Swift Charts）。實線主要值、虛線第二條、豎線是選到的時間與現在。
struct MetricChart: View {
    var metric: Metric
    var points: [HourPoint]
    var selected: Date?
    var now: Date?

    private var isBar: Bool { metric == .precipitation || metric == .uv }

    private var color: Color {
        switch metric {
        case .precipitation: AtmosColor.rain
        case .uv: AtmosColor.uv(.high)
        case .humidity: AtmosColor.rainLight
        case .wind: Color(red: 0.6, green: 0.9, blue: 0.85)
        default: .white
        }
    }

    var body: some View {
        Chart {
            ForEach(points) { p in marks(p) }
            if let now {
                RuleMark(x: .value("現在", now))
                    .foregroundStyle(AtmosColor.tertiaryText)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            if let selected {
                RuleMark(x: .value("選取", selected))
                    .foregroundStyle(.white)
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                AxisGridLine().foregroundStyle(AtmosColor.hairline)
                AxisValueLabel(format: Date.FormatStyle.dateTime.hour().taipei).foregroundStyle(AtmosColor.tertiaryText)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing) { _ in
                AxisGridLine().foregroundStyle(AtmosColor.hairline)
                AxisValueLabel().foregroundStyle(AtmosColor.tertiaryText)
            }
        }
        .chartYScale(domain: .automatic(includesZero: isBar || metric == .humidity))
        .chartLegend(.hidden)
        .accessibilityLabel("\(metric.title)一天的變化")
    }

    @ChartContentBuilder
    private func marks(_ p: HourPoint) -> some ChartContent {
        if let v = metric.value(p) {
            if isBar {
                BarMark(x: .value("時間", p.time, unit: .hour), y: .value(metric.primaryName, v))
                    .foregroundStyle(color.gradient)
                    .cornerRadius(3)
            } else {
                LineMark(x: .value("時間", p.time), y: .value(metric.primaryName, v), series: .value("線", "主要"))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(lineStyle(v))
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
        if let s = metric.secondary(p) {
            LineMark(x: .value("時間", p.time), y: .value(metric.secondaryName ?? "", s), series: .value("線", "第二"))
                .interpolationMethod(.catmullRom)
                .foregroundStyle(Color.white.opacity(0.55))
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
    }

    private func lineStyle(_ v: Double) -> Color {
        (metric == .conditions || metric == .feelsLike) ? AtmosColor.temperature(v) : color
    }
}

/// 降雨機率（CWA 3 小時一段時畫成階梯）。
struct PopChart: View {
    var points: [HourPoint]

    var body: some View {
        Chart(points) { p in
            if let v = p.precipitationProbability {
                AreaMark(x: .value("時間", p.time), y: .value("降雨機率", v))
                    .interpolationMethod(.stepStart)
                    .foregroundStyle(AtmosColor.probability.opacity(0.35))
                LineMark(x: .value("時間", p.time), y: .value("降雨機率", v))
                    .interpolationMethod(.stepStart)
                    .foregroundStyle(AtmosColor.probability)
            }
        }
        .chartYScale(domain: 0...100)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 50, 100]) { v in
                AxisGridLine().foregroundStyle(AtmosColor.hairline)
                AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") }.foregroundStyle(AtmosColor.tertiaryText)
            }
        }
        .accessibilityLabel("降雨機率")
    }
}
