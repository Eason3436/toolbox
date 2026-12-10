import AtmosCore
import Foundation

/// 一個地點的今日資料。每一塊都可能缺：缺就不顯示那塊或寫「沒有資料」，不補 0。
struct WeatherReport: Sendable {
    struct Current: Sendable {
        var stationName: String
        var distance: Double
        var observedAt: Date
        var temperature: Double?
        var humidity: Double?
        var windSpeed: Double?
        var windDirection: Double?
        var gust: Double?
        var weather: String?
        var precipitationToday: Double?
        var uvIndex: Double?
    }

    struct Air: Sendable {
        var snapshot: AirQualitySnapshot
        var distance: Double
    }

    var place: Place
    var town: Town?
    var coordinate: Coordinate
    var generatedAt: Date
    var current: Current?
    var apparentTemperature: Double?
    var todayHigh: Double?
    var todayLow: Double?
    /// 現在這個 3 小時時段的天氣現象（測站沒有天氣描述時用）。
    var nowPeriod: ForecastEntry?
    var hourly: [ForecastEntry] = []
    var periods: [ForecastEntry] = []
    var days: [ForecastDigest.Day] = []
    var forecastIssuedAt: Date?
    var warnings: [WeatherWarning] = []
    var air: Air?
    var airMissingKey = false
    var rain: RainService.Output?
    var sun: Sun.Times?
    /// 各來源的問題（連不上、資料過舊…），畫面上照實列出。
    var problems: [String] = []
    /// 有任何資料是離線時的舊資料。
    var isStale = false

    var weatherText: String? { current?.weather ?? nowPeriod?.weather }
    var isDaytime: Bool { Sun.isDaytime(generatedAt, at: coordinate) }
    var symbol: String { WeatherSymbol.name(weather: weatherText, code: nowPeriod?.weatherCode, daytime: isDaytime) }
}

actor WeatherService {
    static let shared = WeatherService()

    /// 解析過的大檔，同一份資料不要重複解析（O-A0001-001 1.3 MB）。
    private var parsed: [String: (stamp: Date, value: Any)] = [:]

    private func parse<T>(_ name: String, _ r: Feed.Result, _ f: (Data) throws -> T) rethrows -> T {
        if let hit = parsed[name], hit.stamp == r.fetchedAt, let v = hit.value as? T { return v }
        let v = try f(r.data)
        parsed[name] = (r.fetchedAt, v)
        return v
    }

    func report(for place: Place, keys: KeySnapshot, force: Bool = false, offline: Bool = false) async -> WeatherReport {
        let now = Date()
        let town = place.town
        let coordinate = place.coordinate ?? town?.coordinate ?? Coordinate(latitude: 25.0375, longitude: 121.5637)
        var report = WeatherReport(place: place, town: town, coordinate: coordinate, generatedAt: now)
        report.sun = Sun.times(on: now, at: coordinate)
        report.isStale = offline

        // 平行抓：測站（10 分鐘＋每小時兩種）、預報（3 天、1 週）、警特報、AQI、降雨
        let ids = town.flatMap { TownshipDataset.ids(forCounty: $0.county) }
        async let rainTask = rain(place: place, at: coordinate, now: now, force: force, offline: offline)
        async let o3 = fetch("O-A0003-001", folder: "Observation", keys: keys, maxAge: 9 * 60, force: force, offline: offline)
        async let o1 = fetch("O-A0001-001", folder: "Observation", keys: keys, maxAge: 15 * 60, force: force, offline: offline)
        async let warn = fetch("W-C0033-001", folder: "Warning", keys: keys, maxAge: 9 * 60, force: force, offline: offline)
        async let three = fetch(ids?.threeDay, folder: "Forecast", keys: keys, maxAge: 30 * 60, force: force, offline: offline)
        async let week = fetch(ids?.week, folder: "Forecast", keys: keys, maxAge: 60 * 60, force: force, offline: offline)
        async let aqi = fetchAQI(keys: keys, force: force, offline: offline)

        let outcomes = await [o3, o1, warn, three, week]
        for o in outcomes {
            if let p = o.problem { report.problems.append(p) }
            if o.result?.isStale == true, !offline { report.isStale = true }
        }
        let (r3, r1, rw, rThree, rWeek) = (outcomes[0].result, outcomes[1].result, outcomes[2].result, outcomes[3].result, outcomes[4].result)

        // 目前天氣：兩種測站合起來挑最近、有氣溫的
        var stations: [StationObservation] = []
        if let r = r3 { stations += (try? parse("O-A0003", r, StationParser.observations)) ?? [] }
        if let r = r1 { stations += (try? parse("O-A0001", r, StationParser.observations)) ?? [] }
        if let m = StationPicker.nearest(stations, to: coordinate, now: now, maxAge: offline ? .infinity : 90 * 60) {
            let s = m.station
            // 局屬站有天氣描述、自動站常缺：附近 10 公里內有局屬站就借它的天氣描述
            let weather = s.weather ?? StationPicker.nearest(stations, to: coordinate, now: now, maxAge: 90 * 60,
                                                             has: { $0.weather != nil })?.station.weather
            report.current = .init(stationName: s.name, distance: m.distance, observedAt: s.observedAt,
                                   temperature: s.temperature, humidity: s.humidity, windSpeed: s.windSpeed,
                                   windDirection: s.windDirection, gust: s.gust, weather: weather,
                                   precipitationToday: s.precipitationToday, uvIndex: s.uvIndex)
        } else if !stations.isEmpty {
            report.problems.append("10 公里內沒有最近 90 分鐘的測站觀測")
        }

        // 預報
        var threeDay: TownshipForecast?, weekly: TownshipForecast?
        if let town, let r = rThree, let id = ids?.threeDay {
            threeDay = (try? parse(id, r, ForecastParser.townships))?.first { $0.geocode == town.geocode }
        }
        if let town, let r = rWeek, let id = ids?.week {
            weekly = (try? parse(id, r, ForecastParser.townships))?.first { $0.geocode == town.geocode }
        }
        if let threeDay {
            report.hourly = ForecastDigest.points(threeDay, now: now)
            report.periods = ForecastDigest.periods(threeDay, now: now)
            report.nowPeriod = threeDay.period(at: now)
            report.apparentTemperature = ForecastDigest.nearestPoint(threeDay, now: now) { $0.apparentTemperature != nil }?.apparentTemperature
            report.forecastIssuedAt = threeDay.issuedAt
        }
        if let weekly { report.days = ForecastDigest.days(weekly) }
        if let range = ForecastDigest.todayRange(threeDay: threeDay, week: weekly, now: now) {
            // 測站今天實際的最高、最低也算進來
            report.todayHigh = [range.high, report.current?.temperature].compactMap { $0 }.max()
            report.todayLow = [range.low, report.current?.temperature].compactMap { $0 }.min()
        }

        // 警特報：只留所在縣市、還有效的
        if let r = rw, let town {
            let all = (try? WarningParser.countyWarnings(r.data)) ?? []
            report.warnings = all.filter { $0.county == town.county && $0.isActive(at: now) }
        }

        // 空氣品質
        switch await aqi {
        case .missingKey: report.airMissingKey = true
        case .failed(let msg): report.problems.append("空氣品質：\(msg)")
        case .ok(let r):
            if r.isStale { report.isStale = true }
            if let list = try? parse("AQI", r, AirQualityParser.snapshots),
               let near = AirQualityParser.nearest(list, to: coordinate) {
                report.air = .init(snapshot: near.snapshot, distance: near.distance)
            }
        }

        report.rain = await rainTask
        report.problems += report.rain?.problems ?? []
        return report
    }

    private struct Outcome: Sendable {
        var result: Feed.Result?
        var problem: String?
    }

    /// CWA 的整檔資料：S3 為主，有授權碼時 fileapi 備用。id 是 nil（不認得的縣市）就什麼都不做。
    private func fetch(_ id: String?, folder: String, keys: KeySnapshot, maxAge: TimeInterval,
                       force: Bool, offline: Bool) async -> Outcome {
        guard let id else { return Outcome() }
        let name = id + ".json"
        if offline { return Outcome(result: await Feed.shared.cached(name)) }
        do {
            let r = try await Feed.shared.get(name, primary: Endpoints.s3("\(folder)/\(name)"),
                                              fallback: keys.cwa.flatMap { Endpoints.cwaFileAPI(id: id, key: $0) },
                                              maxAge: maxAge, force: force)
            return Outcome(result: r, problem: r.error.map { "\(id)：\($0)（顯示上次的資料）" })
        } catch {
            return Outcome(problem: "\(id)：\(Net.describe(error))")
        }
    }

    private func rain(place: Place, at c: Coordinate, now: Date, force: Bool, offline: Bool) async -> RainService.Output? {
        if offline { return nil }
        return await RainService.shared.forecast(placeID: place.id, at: c, now: now, force: force)
    }

    private enum AQIResult { case ok(Feed.Result), missingKey, failed(String) }

    private func fetchAQI(keys: KeySnapshot, force: Bool, offline: Bool) async -> AQIResult {
        if offline { return await Feed.shared.cached("aqx_p_432.json").map(AQIResult.ok) ?? .missingKey }
        guard let key = keys.moenv else {
            if let cached = await Feed.shared.cached("aqx_p_432.json") { return .ok(cached) }
            return .missingKey
        }
        do {
            return .ok(try await Feed.shared.get("aqx_p_432.json", primary: Endpoints.moenvAQI(key: key), maxAge: 20 * 60, force: force))
        } catch {
            return .failed(Net.describe(error))
        }
    }
}
