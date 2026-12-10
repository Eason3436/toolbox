import AtmosCore
import Foundation

/// 示範情境：只給 SwiftUI Preview 和 CI 的模擬器截圖用（啟動參數 `-AtmosDemo rain`）。
/// 正式使用一定是真實資料；示範資料畫面上會標「示範資料」。
enum DemoScenario: String, CaseIterable {
    case sunny, cloudy, night, approaching, raining, warning

    static var fromLaunchArguments: DemoScenario? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-AtmosDemo"), i + 1 < args.count else { return nil }
        return DemoScenario(rawValue: args[i + 1])
    }

    /// 截圖要停在哪個畫面（`-AtmosScreen detail-conditions`）。
    static var screenArgument: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-AtmosScreen"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    func report(for place: Place) -> WeatherReport {
        let cal = Fmt.taipeiCalendar
        let base: Date = {
            let today = cal.startOfDay(for: Date())
            switch self {
            case .night: return today.addingTimeInterval(22 * 3600 + 15 * 60)
            case .sunny: return today.addingTimeInterval(11 * 3600 + 20 * 60)
            default: return today.addingTimeInterval(15 * 3600 + 40 * 60)
            }
        }()
        let town = place.town ?? TownDirectory.town(geocode: "10007010") ?? TownDirectory.all.first
        let coord = place.coordinate ?? town?.coordinate ?? Coordinate(latitude: 24.08, longitude: 120.54)
        var r = WeatherReport(place: place, town: town, coordinate: coord, generatedAt: base)
        r.isDemo = true
        r.sun = Sun.times(on: base, at: coord)
        r.twilight = Sun.civilTwilight(on: base, at: coord)

        let cond: Condition, temp: Double, cloud: Double
        switch self {
        case .sunny: (cond, temp, cloud) = (.clear, 27, 10)
        case .cloudy: (cond, temp, cloud) = (.cloudy, 22, 75)
        case .night: (cond, temp, cloud) = (.clear, 18, 5)
        case .approaching: (cond, temp, cloud) = (.overcast, 21, 95)
        case .raining, .warning: (cond, temp, cloud) = (.heavyRain, 19, 100)
        }
        let obs = Provenance(provider: .cwa, kind: .observation, product: "測站觀測", stationName: "彰化", stationDistance: 2100, time: base.addingTimeInterval(-600))
        let model = Provenance(provider: .openMeteo, kind: .forecast, product: "示範")
        r.station = .init(name: "彰化", distance: 2100, observedAt: base.addingTimeInterval(-600))
        r.now.temperature = Sourced(temp, obs)
        r.now.apparentTemperature = Sourced(temp - (self == .sunny ? -2 : 2), model)
        r.now.humidity = Sourced(self == .sunny ? 58 : 88, obs)
        r.now.dewPoint = Sourced(temp - 4, obs)
        r.now.windSpeed = Sourced(self == .warning ? 38 : 12, obs)
        r.now.windDirection = 35
        r.now.windGust = Sourced(self == .warning ? 62 : 25, obs)
        r.now.stationPressure = Sourced(1012.4, obs)
        r.now.seaLevelPressure = Sourced(1016.8, model)
        r.now.visibility = Sourced(self == .raining ? 4 : 18, obs)
        r.now.uvIndex = Sourced(self == .sunny ? 7 : (self == .night ? 0 : 2), obs)
        r.now.rainToday = Sourced(self == .raining || self == .warning ? 24.5 : 0, obs)
        r.now.cloudCover = cloud
        r.now.condition = Sourced(cond, obs)
        r.todayHigh = Sourced(temp + 3, model)
        r.todayLow = Sourced(temp - 5, model)

        // 逐時
        var points: [HourPoint] = []
        let startHour = cal.date(bySetting: .minute, value: 0, of: base)!.addingTimeInterval(-3600 * Double(cal.component(.hour, from: base)))
        for i in 0..<(24 * 7) {
            let t = startHour.addingTimeInterval(Double(i) * 3600)
            let hour = cal.component(.hour, from: t)
            var p = HourPoint(time: t)
            let diurnal = sin((Double(hour) - 9) / 24 * 2 * .pi)
            p.temperature = temp - 2 + 4 * diurnal - Double(i / 24) * 0.4
            p.apparentTemperature = (p.temperature ?? 0) - 1.5
            p.humidity = 70 - 15 * diurnal
            p.dewPoint = (p.temperature ?? 0) - 5
            let wet = (self == .raining || self == .warning) ? i < 40 : (self == .approaching ? (i > 15 && i < 30) : (i > 60 && i < 70))
            p.precipitationProbability = wet ? 80 - Double(i % 4) * 10 : 10
            p.precipitation = wet ? 2.5 - Double(i % 3) * 0.6 : 0
            p.windSpeed = 10 + 6 * abs(diurnal)
            p.windGust = (p.windSpeed ?? 0) * 1.9
            p.windDirection = 30 + Double(i % 10) * 4
            p.pressureMSL = 1016 + sin(Double(i) / 12) * 2
            p.visibility = wet ? 6000 : 20000
            p.uvIndex = (6...17).contains(hour) ? max(0, 8 * sin(Double(hour - 6) / 11 * .pi)) : 0
            p.cloudCover = cloud
            p.condition = wet ? .rain : (cond.isWet ? .cloudy : cond)
            p.isDay = (6...17).contains(hour)
            points.append(p)
        }
        r.hourly = HourlySeries(points: points, source: model, popResolutionHours: 1, supplement: nil)
        let conds: [Condition] = [cond, .showers, .partlyCloudy, .clear, .cloudy, .rain, .partlyCloudy]
        r.days = (0..<7).map { d in
            let date = cal.date(byAdding: .day, value: d, to: cal.startOfDay(for: base))!
            return DayForecast(date: date, high: temp + 3 - Double(d % 3), low: temp - 5 - Double(d % 2) * 2,
                               precipitationProbability: [80, 60, 20, 10, 30, 70, 20][d], precipitationSum: [12, 4, 0, 0, 1, 8, 0][d],
                               condition: conds[d], uvIndexMax: [3, 5, 7, 8, 6, 3, 7][d], windSpeedMax: 20, windGustMax: 40,
                               sunrise: nil, sunset: nil, source: Provenance(provider: .cwa, kind: .forecast, product: "示範"))
        }

        // 空氣品質
        let aqi = AirQualitySnapshot(id: "33", stationName: "彰化", county: "彰化縣", coordinate: coord, observedAt: base.addingTimeInterval(-1800),
                                     aqi: self == .sunny ? 78 : 42, status: nil, mainPollutant: self == .sunny ? "細懸浮微粒" : nil,
                                     pollutants: [Pollutant(kind: .pm25, value: 14), Pollutant(kind: .pm10, value: 31), Pollutant(kind: .o3, value: 28),
                                                  Pollutant(kind: .no2, value: 9), Pollutant(kind: .so2, value: 1.2), Pollutant(kind: .co, value: 0.3)])
        r.air = .init(snapshot: aqi, distance: 2100)
        r.airNearby = [r.air!]

        // 短時降雨（示範用的雷達輸入，經過同一個 RainEngine）
        let radarTime = base.addingTimeInterval(-6 * 60)
        let series: [Double?]
        switch self {
        case .approaching: series = [5, 8, 12, 24, 33, 38, 35]
        case .raining, .warning: series = [42, 44, 40, 35, 30, 24, 12]
        default: series = [0, 0, 0, 0, 0, 0, 0]
        }
        var memory = RainMemory()
        let input = RainInputs(now: base, radarTime: radarTime, reflectivity: series, motion: MotionVector(dx: 1.2, dy: 0.4, support: 200))
        let f = RainEngine().evaluate(input, memory: &memory)
        r.rain = RainService.Output(forecast: f, motion: input.motion, gaugeName: nil, gaugeDistance: nil, problems: [], radar: nil)

        if self == .warning, let county = town?.county {
            let w = WeatherWarning(county: county, geocode: "", phenomenon: "豪雨", significance: "特報",
                                   validFrom: base.addingTimeInterval(-3600), validUntil: base.addingTimeInterval(20 * 3600), areas: [])
            let b = WarningBulletin(title: "豪雨特報", phenomenon: "豪雨", significance: "特報", issuedAt: base.addingTimeInterval(-3600),
                                    updatedAt: nil, validFrom: w.validFrom, validUntil: w.validUntil,
                                    text: "（示範文字）鋒面影響，今日中部地區有局部豪雨發生的機率，請注意瞬間大雨、雷擊及強陣風。",
                                    areas: [county])
            r.warnings = [.init(warning: w, bulletin: b)]
        }
        return r
    }
}
