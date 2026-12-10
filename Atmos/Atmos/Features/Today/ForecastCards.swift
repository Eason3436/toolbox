import AtmosCore
import SwiftUI

/// 逐時氣溫（CWA 的時間點）＋ 3 小時時段的天氣與降雨機率。兩排各照原始時間，不補成逐時。
struct HourlyCard: View {
    var points: [ForecastEntry]
    var periods: [ForecastEntry]
    var report: WeatherReport

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: "氣溫", systemImage: "thermometer.medium")
            ScrollView(.horizontal) {
                HStack(spacing: 18) {
                    ForEach(points, id: \.start) { p in
                        VStack(spacing: 6) {
                            Text(Fmt.hour(p.start)).font(.caption).foregroundStyle(.secondary)
                            Text(Fmt.temp(p.temperature)).font(.callout.weight(.medium)).monospacedDigit()
                            if let a = p.apparentTemperature, let t = p.temperature, abs(a - t) >= 1 {
                                Text("體感 \(Fmt.temp(a))").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .scrollIndicators(.hidden)

            Divider()
            CardTitle(text: "每 3 小時天氣與降雨機率", systemImage: "cloud.sun.rain")
            ScrollView(.horizontal) {
                HStack(spacing: 18) {
                    ForEach(periods, id: \.start) { p in
                        VStack(spacing: 6) {
                            Text("\(Fmt.hour(p.start))–\(Fmt.hour(p.end ?? p.start))")
                                .font(.caption).foregroundStyle(.secondary)
                            Image(systemName: WeatherSymbol.name(weather: p.weather, code: p.weatherCode,
                                                                 daytime: daytime(p.start)))
                                .symbolRenderingMode(.multicolor)
                                .font(.title3)
                                .frame(height: 26)
                            Text(p.precipitationProbability.map { "\(Int($0))%" } ?? "—")
                                .font(.caption.weight(.medium)).monospacedDigit()
                                .foregroundStyle((p.precipitationProbability ?? 0) >= 30 ? AnyShapeStyle(Color.cyan) : AnyShapeStyle(.secondary))
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(Fmt.hour(p.start)) 到 \(Fmt.hour(p.end ?? p.start))，\(p.weather ?? "")，降雨機率 \(p.precipitationProbability.map { "\(Int($0))%" } ?? "沒有資料")")
                    }
                }
            }
            .scrollIndicators(.hidden)
            Text("鄉鎮預報 · 發布 \(report.forecastIssuedAt.map(Fmt.time) ?? "—")").font(.caption2).foregroundStyle(.tertiary)
        }
        .card()
    }

    private func daytime(_ d: Date) -> Bool { Sun.isDaytime(d.addingTimeInterval(90 * 60), at: report.coordinate) }
}

/// 一週：每天白天＋晚上兩個 12 小時時段。
struct WeekCard: View {
    var days: [ForecastDigest.Day]

    private var lowest: Double { days.compactMap(\.low).min() ?? 0 }
    private var highest: Double { days.compactMap(\.high).max() ?? 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "一週", systemImage: "calendar")
            ForEach(days) { d in
                HStack(spacing: 10) {
                    Text(label(d.date)).frame(width: 44, alignment: .leading)
                    Image(systemName: WeatherSymbol.name(weather: d.main?.weather, code: d.main?.weatherCode, daytime: d.day != nil))
                        .symbolRenderingMode(.multicolor)
                        .frame(width: 28)
                    Text(d.precipitationProbability.map { "\(Int($0))%" } ?? "")
                        .font(.caption.weight(.medium)).monospacedDigit()
                        .foregroundStyle(.cyan)
                        .frame(width: 38, alignment: .leading)
                    Text(Fmt.temp(d.low)).foregroundStyle(.secondary).monospacedDigit().frame(width: 36, alignment: .trailing)
                    RangeBar(low: d.low, high: d.high, min: lowest, max: highest)
                    Text(Fmt.temp(d.high)).monospacedDigit().frame(width: 36, alignment: .trailing)
                }
                .font(.callout)
                .padding(.vertical, 2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(label(d.date))，\(d.main?.weather ?? "")，最低 \(Fmt.temp(d.low))，最高 \(Fmt.temp(d.high))，降雨機率 \(d.precipitationProbability.map { "\(Int($0))%" } ?? "沒有資料")")
            }
        }
        .card()
    }

    private func label(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = Taipei.timeZone
        if cal.isDateInToday(d) { return "今天" }
        return d.formatted(.dateTime.weekday(.abbreviated))
    }
}

private struct RangeBar: View {
    var low: Double?
    var high: Double?
    var min: Double
    var max: Double

    var body: some View {
        GeometryReader { geo in
            let span = Swift.max(max - min, 1)
            let a = ((low ?? min) - min) / span, b = ((high ?? max) - min) / span
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.15))
                Capsule()
                    .fill(LinearGradient(colors: [.cyan, .yellow, .orange], startPoint: .leading, endPoint: .trailing))
                    .frame(width: Swift.max(6, geo.size.width * (b - a)))
                    .offset(x: geo.size.width * a)
            }
        }
        .frame(height: 5)
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// 空氣品質（環境部）。沒有金鑰時說明要去設定。
struct AirCard: View {
    var air: WeatherReport.Air?
    var missingKey: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "空氣品質", systemImage: "aqi.medium")
            if let air, let aqi = air.snapshot.aqi, let cat = air.snapshot.category {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(aqi.formatted()).font(.system(size: 36, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(cat.label).font(.headline).foregroundStyle(color(cat))
                }
                AQIScale(aqi: aqi)
                HStack(spacing: 16) {
                    pollutant(.pm25)
                    pollutant(.pm10)
                    pollutant(.o3)
                }
                .font(.footnote)
                Text("\(air.snapshot.stationName)測站 · \(Fmt.distance(air.distance))\(air.snapshot.observedAt.map { " · \(Fmt.time($0)) 發布" } ?? "")")
                    .font(.caption2).foregroundStyle(.tertiary)
            } else if missingKey {
                Text("在「設定 › 資料來源」輸入環境部 API Key 後顯示 AQI。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("25 公里內沒有空氣品質測站的資料").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    @ViewBuilder private func pollutant(_ k: PollutantKind) -> some View {
        if let v = air?.snapshot.value(k) {
            VStack(alignment: .leading, spacing: 2) {
                Text(k.label).foregroundStyle(.secondary)
                Text("\(Fmt.number(v)) \(k.unit)").monospacedDigit()
            }
        }
    }

    private func color(_ c: AQICategory) -> Color {
        switch c {
        case .good: .green
        case .moderate: .yellow
        case .sensitive: .orange
        case .unhealthy: .red
        case .veryUnhealthy: .purple
        case .hazardous: Color(red: 0.55, green: 0.1, blue: 0.2)
        }
    }
}

/// AQI 官方色帶（0–300+），標出目前位置。
private struct AQIScale: View {
    var aqi: Int

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: [.green, .yellow, .orange, .red, .purple], startPoint: .leading, endPoint: .trailing))
                Circle().fill(.white).frame(width: 9, height: 9)
                    .offset(x: geo.size.width * min(1, Double(aqi) / 300) - 4.5)
            }
        }
        .frame(height: 6)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}

/// 紫外線、風、濕度、日出日落、今日雨量。
struct DetailsGrid: View {
    var report: WeatherReport

    var body: some View {
        let c = report.current
        let uv = c?.uvIndex ?? report.days.first(where: { $0.day != nil })?.uvIndex
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
            tile("紫外線", "sun.max", value: uv.map { Fmt.number($0, digits: 0) } ?? "—",
                 note: c?.uvIndex != nil ? "測站觀測" : (uv != nil ? "明天白天預報" : "沒有資料"))
            tile("風", "wind", value: Fmt.wind(c?.windSpeed),
                 note: [Fmt.compass(c?.windDirection), c?.gust.map { "陣風 \(Fmt.wind($0))" }].compactMap { $0 }.joined(separator: " · "))
            tile("濕度", "humidity", value: c?.humidity.map { "\(Int($0))%" } ?? "—", note: "")
            tile("今日雨量", "drop", value: c?.precipitationToday.map { "\(Fmt.number($0)) mm" } ?? "—", note: "測站今日累積")
            if let sun = report.sun {
                tile("日出", "sunrise", value: Fmt.time(sun.sunrise), note: "")
                tile("日落", "sunset", value: Fmt.time(sun.sunset), note: "")
            }
        }
    }

    private func tile(_ title: String, _ symbol: String, value: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CardTitle(text: title, systemImage: symbol)
            Text(value).font(.title2.weight(.medium)).monospacedDigit()
            Text(note.isEmpty ? " " : note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// 資料來源與問題：照實列出，不藏。
struct SourcesFooter: View {
    var report: WeatherReport

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(report.problems, id: \.self) { p in
                Label(p, systemImage: "exclamationmark.circle").font(.caption)
            }
            Text("資料來源：中央氣象署、環境部開放資料。降雨外延與雨強分級為 App 的估計。")
                .font(.caption2)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }
}
