import AtmosCore
import Charts
import SwiftUI

/// 接下來一小時的雨。只有 10 分鐘外延時才畫 mm/h 長條；
/// 只有 CWA 1 小時累積量時只寫累積 mm，不畫成逐分鐘。
struct RainCard: View {
    var output: RainService.Output
    var now: Date

    @State private var selected: Date?

    private var f: RainForecast { output.forecast }
    private var summary: RainSummary { RainSummary.make(f, now: now) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: "接下來一小時", systemImage: "umbrella")
            VStack(alignment: .leading, spacing: 4) {
                Text(summary.headline)
                    .font(.title3.weight(.semibold))
                Text(summary.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            if f.resolutionMinutes == 10, !f.segments.isEmpty {
                chart
                selectionLine
            } else if let acc = f.cwaAccumulation1h {
                Text("CWA 未來 1 小時累積雨量 \(Fmt.number(acc)) mm")
                    .font(.subheadline.monospacedDigit())
            }
            footer
        }
        .card()
    }

    // MARK: - 圖

    private var maxRate: Double { max(5, (f.segments.compactMap(\.rate).max() ?? 0) * 1.2) }

    private var chart: some View {
        Chart {
            ForEach(Array(f.segments.enumerated()), id: \.offset) { _, s in
                if let rate = s.rate {
                    BarMark(xStart: .value("開始", s.start), xEnd: .value("結束", s.end), y: .value("雨強", rate))
                        .foregroundStyle(color(for: s.intensity ?? .none).opacity(isSelected(s) || selected == nil ? 1 : 0.45))
                        .cornerRadius(4)
                        .accessibilityLabel(Text("\(Fmt.time(s.start)) 到 \(Fmt.time(s.end))"))
                        .accessibilityValue(Text(rateText(rate)))
                } else {
                    // 缺資料不是 0：畫成淡淡的整格
                    RectangleMark(xStart: .value("開始", s.start), xEnd: .value("結束", s.end),
                                  yStart: .value("下", 0), yEnd: .value("上", maxRate))
                        .foregroundStyle(Color.gray.opacity(0.15))
                        .accessibilityLabel(Text("\(Fmt.time(s.start)) 到 \(Fmt.time(s.end))"))
                        .accessibilityValue(Text("沒有資料"))
                }
            }
            RuleMark(y: .value("小雨門檻", RainIntensity.threshold))
                .foregroundStyle(Color.gray.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            if let selected {
                RuleMark(x: .value("選取", selected))
                    .foregroundStyle(Color.white.opacity(0.6))
            }
        }
        .chartYScale(domain: 0...maxRate)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text(Fmt.number(v, digits: 0)) }
                }
            }
        }
        .chartYAxisLabel("mm/h", position: .trailing)
        .chartXAxis {
            AxisMarks(values: .stride(by: .minute, count: 20)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour().minute())
            }
        }
        .chartXSelection(value: $selected)
        .sensoryFeedback(.selection, trigger: selectedSegment?.start)
        .frame(height: 140)
    }

    private var selectedSegment: RainSegment? {
        guard let selected else { return nil }
        return f.segments.first { $0.start <= selected && selected < $0.end }
    }

    private func isSelected(_ s: RainSegment) -> Bool { selectedSegment?.start == s.start }

    @ViewBuilder private var selectionLine: some View {
        if let s = selectedSegment {
            HStack {
                Text("\(Fmt.time(s.start))–\(Fmt.time(s.end))")
                Spacer()
                Text(s.rate.map(rateText) ?? "沒有資料")
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func rateText(_ rate: Double) -> String {
        let i = RainIntensity(rate: rate)
        return i == .none ? "無雨" : "約 \(Fmt.number(rate)) mm/h · \(i.label)"
    }

    private func color(for i: RainIntensity) -> Color {
        switch i {
        case .none: Color.gray.opacity(0.35)
        case .light: Color(red: 0.45, green: 0.72, blue: 1)
        case .moderate: Color(red: 0.2, green: 0.5, blue: 0.95)
        case .heavy: Color(red: 0.42, green: 0.32, blue: 0.9)
        case .violent: Color(red: 0.85, green: 0.25, blue: 0.55)
        }
    }

    // MARK: - 來源

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("資料 \(Fmt.time(f.issuedAt))（\(Fmt.ago(f.issuedAt, now: now))）")
            if f.resolutionMinutes == 10 {
                Text("雨強由雷達回波換算（Z = 200R^1.6），分級為 App 自訂，不是 CWA 的大雨／豪雨特報。")
            }
            if let name = output.gaugeName, let d = output.gaugeDistance {
                Text("對照雨量站：\(name)（\(Fmt.distance(d))）")
            }
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
    }
}
