import AtmosCore
import SwiftUI

/// 空氣品質詳細：AQI、官方分級、各污染物、附近其他測站。
struct AirQualityDetail: View {
    var report: WeatherReport

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.cardGap) {
            if let a = report.air {
                let s = a.snapshot
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(s.stationName)站 · \(Fmt.distance(a.distance))\(s.observedAt.map { " · \(Fmt.time($0)) 發布" } ?? "")")
                        .font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(s.aqi.map { "\($0)" } ?? "—").font(AtmosFont.hero(64))
                        if let c = s.category { Text(c.label).font(.title2.weight(.semibold)) }
                    }
                    if let aqi = s.aqi { AQIBar(aqi: aqi).frame(height: 8) }
                    if let c = s.category { Text(c.advice).font(AtmosFont.secondary) }
                }
                .atmosCard()

                VStack(alignment: .leading, spacing: 8) {
                    Text("污染物").font(.headline)
                    ForEach(s.pollutants, id: \.kind) { p in
                        HStack {
                            Text(p.kind.label)
                            Spacer()
                            Text("\(Fmt.number(p.value)) \(p.kind.unit)").monospacedDigit()
                        }
                        .font(AtmosFont.secondary)
                    }
                    if let m = s.mainPollutant, !m.isEmpty {
                        Text("主要污染物：\(m)").font(.caption).foregroundStyle(AtmosColor.secondaryText)
                    }
                }
                .atmosCard()
            } else {
                Text(report.airMissingKey ? "需要環境部 API Key（設定 › 資料來源）" : "25 公里內沒有空品測站，或暫時拿不到資料")
                    .font(AtmosFont.secondary).atmosCard()
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("分級").font(.headline)
                ForEach(AQICategory.allCases, id: \.self) { c in
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 3).fill(AtmosColor.aqi(c)).frame(width: 14, height: 14)
                        Text(c.label)
                        Spacer()
                        Text(range(c)).monospacedDigit().foregroundStyle(AtmosColor.secondaryText)
                    }
                    .font(AtmosFont.secondary)
                }
            }
            .atmosCard()

            if report.airNearby.count > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    Text("附近測站").font(.headline)
                    ForEach(report.airNearby, id: \.snapshot.id) { a in
                        HStack {
                            Text(a.snapshot.stationName)
                            Text(Fmt.distance(a.distance)).foregroundStyle(AtmosColor.tertiaryText)
                            Spacer()
                            if let aqi = a.snapshot.aqi, let c = a.snapshot.category {
                                Circle().fill(AtmosColor.aqi(c)).frame(width: 8, height: 8)
                                Text("\(aqi)").monospacedDigit()
                            } else {
                                Text("—")
                            }
                        }
                        .font(AtmosFont.secondary)
                    }
                }
                .atmosCard()
            }
            Text("空氣品質預報尚未提供（環境部預報資料集的欄位還沒驗證）。")
                .font(.caption).foregroundStyle(AtmosColor.tertiaryText)
        }
    }

    private func range(_ c: AQICategory) -> String {
        switch c {
        case .good: "0–50"
        case .moderate: "51–100"
        case .sensitive: "101–150"
        case .unhealthy: "151–200"
        case .veryUnhealthy: "201–300"
        case .hazardous: "301–500"
        }
    }
}

/// 日出日落詳細：選到的那一天。
struct SunDetail: View {
    var report: WeatherReport
    var day: Date

    var body: some View {
        let noon = day.addingTimeInterval(12 * 3600)
        let t = Sun.times(on: noon, at: report.coordinate)
        let tw = Sun.civilTwilight(on: noon, at: report.coordinate)
        let isToday = Fmt.taipeiCalendar.isDate(day, inSameDayAs: report.generatedAt)
        VStack(alignment: .leading, spacing: Spacing.cardGap) {
            VStack(alignment: .leading, spacing: 10) {
                SunArc(sunrise: t?.sunrise, sunset: t?.sunset, now: isToday ? report.generatedAt : .distantPast)
                    .frame(height: 110)
                if let t {
                    HStack {
                        stat("日出", Fmt.time(t.sunrise), "sunrise.fill")
                        Spacer()
                        stat("日落", Fmt.time(t.sunset), "sunset.fill")
                    }
                    Text("白天 \(Fmt.duration(t.sunset.timeIntervalSince(t.sunrise)))")
                        .font(AtmosFont.secondary).foregroundStyle(AtmosColor.secondaryText)
                } else {
                    Text("算不出這一天的日出日落").font(AtmosFont.secondary)
                }
            }
            .atmosCard()

            if let tw {
                VStack(alignment: .leading, spacing: 8) {
                    Text("民用曙暮光").font(.headline)
                    HStack {
                        Text("天亮"); Spacer(); Text(Fmt.time(tw.sunrise)).monospacedDigit()
                    }
                    HStack {
                        Text("天黑"); Spacer(); Text(Fmt.time(tw.sunset)).monospacedDigit()
                    }
                }
                .font(AtmosFont.secondary)
                .atmosCard()
            }
        }
    }

    private func stat(_ title: String, _ value: String, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol).symbolRenderingMode(.multicolor).font(.caption).foregroundStyle(AtmosColor.secondaryText)
            Text(value).font(AtmosFont.metric)
        }
    }
}
