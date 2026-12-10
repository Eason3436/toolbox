import AtmosCore
import SwiftUI

/// 空氣品質（寬卡）。顏色是環境部官方分級色。
struct AirQualityCard: View {
    var report: WeatherReport

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "空氣品質", systemImage: "aqi.medium",
                       trailing: report.air.map { "\($0.snapshot.stationName)站 \(Fmt.distance($0.distance))" })
            if let a = report.air, let aqi = a.snapshot.aqi, let cat = a.snapshot.category {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(aqi)").font(AtmosFont.metricLarge)
                    Text(cat.label).font(.title3.weight(.semibold))
                }
                AQIBar(aqi: aqi).frame(height: 6)
                Text(cat.advice).font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText).lineLimit(2)
                if let p = a.snapshot.mainPollutant, !p.isEmpty {
                    Text("主要污染物：\(p)").font(.caption).foregroundStyle(AtmosColor.tertiaryText)
                }
            } else if report.airMissingKey {
                Text("需要環境部 API Key").font(.headline)
                Text("在地點清單 › 設定 › 資料來源輸入後才會顯示空氣品質。").font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
            } else if let a = report.air {
                Text("\(a.snapshot.stationName)站目前沒有 AQI 數值").font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
            } else {
                Text("25 公里內沒有空品測站，或暫時拿不到資料").font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
            }
        }
        .atmosCard()
    }
}

/// AQI 0–300+ 的官方色帶與目前位置。
struct AQIBar: View {
    var aqi: Int

    var body: some View {
        GeometryReader { geo in
            let stops = AQICategory.allCases.map { AtmosColor.aqi($0) }
            let x = CGFloat(min(Double(aqi), 300) / 300) * geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing))
                Circle().fill(.white).overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1.5))
                    .frame(width: 10, height: 10)
                    .offset(x: x - 5)
            }
        }
    }
}

/// 各項數值的小卡（兩欄）。沒有資料的項目不放（不補 0）。
struct MetricGrid: View {
    var report: WeatherReport
    var onDetail: (Metric) -> Void

    var body: some View {
        let cards = available
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Spacing.cardGap), GridItem(.flexible(), spacing: Spacing.cardGap)],
                  spacing: Spacing.cardGap) {
            ForEach(cards) { m in
                MetricTile(metric: m, report: report)
                    .cardButton { onDetail(m) }
            }
        }
    }

    private var available: [Metric] {
        let n = report.now
        var out: [Metric] = []
        if n.windSpeed != nil { out.append(.wind) }
        if n.uvIndex != nil || report.currentHour?.uvIndex != nil { out.append(.uv) }
        if n.humidity != nil { out.append(.humidity) }
        if report.sun != nil { out.append(.sun) }
        if n.apparentTemperature != nil { out.append(.feelsLike) }
        if n.stationPressure != nil || n.seaLevelPressure != nil { out.append(.pressure) }
        if n.visibility != nil { out.append(.visibility) }
        out.append(.precipitation)
        return out
    }
}

struct MetricTile: View {
    var metric: Metric
    var report: WeatherReport

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(title: metric.title, systemImage: metric.systemImage)
            content
            Spacer(minLength: 0)
        }
        .frame(height: 150, alignment: .top)
        .atmosCard(padding: 14)
        .accessibilityElement(children: .combine)
    }

    private var n: WeatherReport.Now { report.now }

    @ViewBuilder
    private var content: some View {
        switch metric {
        case .wind: wind
        case .uv: uv
        case .humidity: humidity
        case .sun: sun
        case .feelsLike: feelsLike
        case .pressure: pressure
        case .visibility: visibility
        case .precipitation: rainToday
        default: EmptyView()
        }
    }

    private var wind: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(n.windSpeed.map { "\(Int($0.value.rounded()))" } ?? "—").font(AtmosFont.metric)
                Text("km/h").font(.caption).foregroundStyle(AtmosColor.secondaryText)
                if let g = n.windGust {
                    Text("陣風 \(Int(g.value.rounded()))").font(.caption).foregroundStyle(AtmosColor.secondaryText)
                }
            }
            Spacer(minLength: 0)
            Compass(direction: n.windDirection).frame(width: 70, height: 70)
        }
    }

    private var uv: some View {
        let v = n.uvIndex?.value ?? report.currentHour?.uvIndex ?? 0
        let c = UVCategory(index: v)
        return VStack(alignment: .leading, spacing: 6) {
            Text(Fmt.number(v, digits: 0)).font(AtmosFont.metric)
            Text(c.label).font(.headline)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(LinearGradient(colors: UVCategory.allCases.map { AtmosColor.uv($0) }, startPoint: .leading, endPoint: .trailing))
                    Circle().fill(.white).frame(width: 8, height: 8)
                        .offset(x: CGFloat(min(v, 11) / 11) * geo.size.width - 4)
                }
            }
            .frame(height: 5)
            if n.uvIndex == nil { SourceTag(text: "預報") }
        }
    }

    private var humidity: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Fmt.percent(n.humidity?.value)).font(AtmosFont.metric)
            if let d = n.dewPoint {
                Text("露點 \(Fmt.temp(d.value))").font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
            }
        }
    }

    private var sun: some View {
        let t = report.sun
        return VStack(alignment: .leading, spacing: 4) {
            SunArc(sunrise: t?.sunrise, sunset: t?.sunset, now: report.generatedAt).frame(height: 44)
            if let t {
                let now = report.generatedAt
                // 日落後顯示明天的日出
                let next = now > t.sunset ? (Sun.times(on: now.addingTimeInterval(86400), at: report.coordinate)?.sunrise ?? t.sunrise) : t.sunrise
                let showsSunrise = now < t.sunrise || now > t.sunset
                Text(Fmt.time(showsSunrise ? next : t.sunset)).font(.title3.weight(.medium).monospacedDigit())
                Text(showsSunrise ? "日出" : "日落").font(.caption).foregroundStyle(AtmosColor.secondaryText)
            }
        }
    }

    private var feelsLike: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Fmt.temp(n.apparentTemperature?.value)).font(AtmosFont.metric)
            Text(FeelsLike.reason(report)).font(.caption).foregroundStyle(AtmosColor.secondaryText).lineLimit(3)
        }
    }

    private var pressure: some View {
        let p = n.stationPressure ?? n.seaLevelPressure
        return VStack(alignment: .leading, spacing: 4) {
            Text(p.map { Fmt.number($0.value, digits: 0) } ?? "—").font(AtmosFont.metric)
            Text(n.stationPressure != nil ? "hPa · 測站氣壓" : "hPa · 海平面（模型）")
                .font(.caption).foregroundStyle(AtmosColor.secondaryText)
            if let trend = PressureTrend.make(report) {
                Label(trend.text, systemImage: trend.symbol).font(.caption).foregroundStyle(AtmosColor.secondaryText)
            }
        }
    }

    private var visibility: some View {
        let v = n.visibility?.value
        return VStack(alignment: .leading, spacing: 4) {
            Text(v.map { "\(Fmt.number($0)) km" } ?? "—").font(AtmosFont.metric)
            Text(v.map { $0 >= 10 ? "很清楚" : ($0 >= 4 ? "普通" : ($0 >= 1 ? "較差" : "很差")) } ?? "")
                .font(.caption).foregroundStyle(AtmosColor.secondaryText)
        }
    }

    private var rainToday: some View {
        let next24 = report.nextHours(24).compactMap(\.precipitation).reduce(0, +)
        return VStack(alignment: .leading, spacing: 4) {
            Text(n.rainToday.map { Fmt.mm($0.value) } ?? "—").font(AtmosFont.metric)
            Text("今天累積（測站）").font(.caption).foregroundStyle(AtmosColor.secondaryText)
            if report.hourly != nil {
                Text("未來 24 小時預報約 \(Fmt.mm(next24))").font(.caption).foregroundStyle(AtmosColor.secondaryText)
            }
        }
    }
}

/// 體感溫度跟氣溫差多少、為什麼。
enum FeelsLike {
    static func reason(_ r: WeatherReport) -> String {
        guard let a = r.now.apparentTemperature?.value, let t = r.now.temperature?.value else { return "" }
        let d = a - t
        if abs(d) < 1.5 { return "和實際氣溫差不多" }
        if d > 0 { return (r.now.humidity?.value ?? 0) >= 70 ? "濕度高，感覺比較熱" : "感覺比實際氣溫熱" }
        return (r.now.windSpeed?.value ?? 0) >= 15 ? "風讓體感比較冷" : "感覺比實際氣溫冷"
    }
}

/// 氣壓趨勢：模型的海平面氣壓，現在到 3 小時後。
struct PressureTrend {
    var text: String
    var symbol: String

    static func make(_ r: WeatherReport) -> PressureTrend? {
        let hours = r.nextHours(4)
        guard let a = hours.first?.pressureMSL, let b = hours.last?.pressureMSL else { return nil }
        let d = b - a
        if d > 1 { return PressureTrend(text: "上升中", symbol: "arrow.up.right") }
        if d < -1 { return PressureTrend(text: "下降中", symbol: "arrow.down.right") }
        return PressureTrend(text: "持平", symbol: "arrow.forward")
    }
}

/// 風向羅盤：箭頭指向風吹去的方向。
struct Compass: View {
    var direction: Double?

    var body: some View {
        ZStack {
            Circle().stroke(AtmosColor.hairline, lineWidth: 1)
            ForEach(0..<4) { i in
                Text(["北", "東", "南", "西"][i])
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(AtmosColor.tertiaryText)
                    .offset(y: -28)
                    .rotationEffect(.degrees(Double(i) * 90))
            }
            if let d = direction {
                Image(systemName: "location.north.fill")
                    .font(.title3)
                    .rotationEffect(.degrees(d + 180))
                    .animation(Motion.layout, value: d)
            } else {
                Text("—")
            }
        }
        .accessibilityLabel(Fmt.compass(direction) ?? "風向不明")
    }
}

/// 太陽弧線：日出到日落一條拋物線，現在的位置一個點。
struct SunArc: View {
    var sunrise: Date?
    var sunset: Date?
    var now: Date

    var body: some View {
        Canvas { ctx, size in
            let base = size.height - 4
            var line = Path()
            line.move(to: CGPoint(x: 0, y: base))
            line.addLine(to: CGPoint(x: size.width, y: base))
            ctx.stroke(line, with: .color(AtmosColor.hairline), lineWidth: 1)
            var arc = Path()
            for i in 0...40 {
                let k = Double(i) / 40
                let p = CGPoint(x: size.width * k, y: base - sin(k * .pi) * (size.height - 8))
                if i == 0 { arc.move(to: p) } else { arc.addLine(to: p) }
            }
            ctx.stroke(arc, with: .color(.white.opacity(0.5)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            guard let sunrise, let sunset, sunset > sunrise else { return }
            let k = now.timeIntervalSince(sunrise) / sunset.timeIntervalSince(sunrise)
            guard k >= 0, k <= 1 else { return }
            let p = CGPoint(x: size.width * k, y: base - sin(k * .pi) * (size.height - 8))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.yellow))
        }
        .accessibilityHidden(true)
    }
}
