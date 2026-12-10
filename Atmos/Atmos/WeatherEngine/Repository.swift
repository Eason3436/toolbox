import AtmosCore
import Foundation

/// 多來源天氣引擎：平行向各來源要資料（都經過 Feed 的磁碟快取與條件式下載），
/// 再由 AtmosCore 的 Resolver 依偏好與可用性選來源，組成一份 WeatherReport。
///
/// 來源（docs/WEATHER_PROVIDERS.md）：
/// - 中央氣象署：測站觀測、鄉鎮預報、警特報（判定＋全文）、雷達（短時降雨，NowcastEngine）
/// - Open-Meteo：逐時序列、10 天預報（模型）
/// - 環境部：AQI（台灣官方）
actor WeatherRepository {
    static let shared = WeatherRepository()

    /// 解析過的大檔，同一份資料不重複解析（O-A0001-001 1.3 MB）。
    private var parsed: [String: (stamp: Date, value: Any)] = [:]

    private func parse<T>(_ name: String, _ r: Feed.Result, _ f: (Data) throws -> T) rethrows -> T {
        if let hit = parsed[name], hit.stamp == r.fetchedAt, let v = hit.value as? T { return v }
        let v = try f(r.data)
        parsed[name] = (r.fetchedAt, v)
        return v
    }

    func report(for place: Place, keys: KeySnapshot, preference: SourcePreference,
                force: Bool = false, offline: Bool = false) async -> WeatherReport {
        let now = Date()
        let town = place.town
        let coordinate = place.coordinate ?? town?.coordinate ?? Coordinate(latitude: 25.0375, longitude: 121.5637)
        var report = WeatherReport(place: place, town: town, coordinate: coordinate, generatedAt: now, preference: preference)
        report.sun = Sun.times(on: now, at: coordinate)
        report.twilight = Sun.civilTwilight(on: now, at: coordinate)
        report.isStale = offline
        let cal = Fmt.taipeiCalendar

        let ids = town.flatMap { TownshipDataset.ids(forCounty: $0.county) }
        async let rainTask = nowcast(place: place, at: coordinate, now: now, force: force, offline: offline)
        async let o3 = fetch("O-A0003-001", folder: "Observation", keys: keys, maxAge: 9 * 60, force: force, offline: offline)
        async let o1 = fetch("O-A0001-001", folder: "Observation", keys: keys, maxAge: 9 * 60, force: force, offline: offline)
        async let warn = fetch("W-C0033-001", folder: "Warning", keys: keys, maxAge: 9 * 60, force: force, offline: offline)
        async let warnText = fetch("W-C0033-002", folder: "Warning", keys: keys, maxAge: 9 * 60, force: force, offline: offline)
        async let three = fetch(ids?.threeDay, folder: "Forecast", keys: keys, maxAge: 30 * 60, force: force, offline: offline)
        async let week = fetch(ids?.week, folder: "Forecast", keys: keys, maxAge: 60 * 60, force: force, offline: offline)
        async let aqi = fetchAQI(keys: keys, force: force, offline: offline)
        async let omTask = fetchOpenMeteo(at: coordinate, model: preference.model, force: force, offline: offline)

        let outcomes = await [o3, o1, warn, warnText, three, week]
        for o in outcomes {
            if let p = o.problem { report.problems.append(p) }
            if o.result?.isStale == true, !offline { report.isStale = true }
        }
        let (r3, r1, rw, rwt, rThree, rWeek) = (outcomes[0].result, outcomes[1].result, outcomes[2].result,
                                               outcomes[3].result, outcomes[4].result, outcomes[5].result)
        let om = await omTask
        report.openMeteo = om.forecast
        if let p = om.problem { report.problems.append(p) }

        // 預報
        var threeDay: TownshipForecast?, weekly: TownshipForecast?
        if let town, let r = rThree, let id = ids?.threeDay {
            threeDay = (try? parse(id, r, ForecastParser.townships))?.first { $0.geocode == town.geocode }
        }
        if let town, let r = rWeek, let id = ids?.week {
            weekly = (try? parse(id, r, ForecastParser.townships))?.first { $0.geocode == town.geocode }
        }
        report.hourly = Resolver.hourly(om: om.forecast, cwa: threeDay, preference: preference, calendar: cal)
        report.days = Resolver.daily(om: om.forecast, cwaWeek: weekly, preference: preference, calendar: cal, now: now)

        // 現在：測站觀測優先（10 公里內、90 分鐘內），沒有才用模型
        var stations: [StationObservation] = []
        if let r = r3 { stations += (try? parse("O-A0003", r, StationParser.observations)) ?? [] }
        if let r = r1 { stations += (try? parse("O-A0001", r, StationParser.observations)) ?? [] }
        resolveNow(&report, stations: stations, threeDay: threeDay, om: om.forecast, now: now, offline: offline)

        // 今天最高／最低：一週預報今天的時段＋3 天預報今天的時間點＋測站今天實測
        // 下午以後 CWA 只剩今晚的時段，已經過去的時間用 Open-Meteo 今天（含過去小時）的高低溫補
        if let range = ForecastDigest.todayRange(threeDay: threeDay, week: weekly, now: now) {
            let omDay = om.forecast?.days.first(where: { cal.isDate($0.date, inSameDayAs: now) })
            let src = Provenance(provider: .cwa, kind: .forecast, product: omDay == nil ? "鄉鎮預報＋測站" : "鄉鎮預報＋測站＋Open-Meteo", time: threeDay?.issuedAt)
            let obs = report.now.temperature?.source.kind == .observation ? report.now.temperature?.value : nil
            report.todayHigh = Sourced([range.high, obs, omDay?.high].compactMap { $0 }.max()!, src)
            report.todayLow = Sourced([range.low, obs, omDay?.low].compactMap { $0 }.min()!, src)
        } else if let d = om.forecast?.days.first(where: { cal.isDate($0.date, inSameDayAs: now) }), let hi = d.high, let lo = d.low {
            let src = Provenance(provider: .openMeteo, kind: .forecast, product: om.forecast?.model.label)
            report.todayHigh = Sourced(hi, src)
            report.todayLow = Sourced(lo, src)
        }

        // 警特報：所在縣市、還有效的；有全文就附上
        if let r = rw, let town {
            let all = (try? WarningParser.countyWarnings(r.data)) ?? []
            let bulletins = rwt.flatMap { try? WarningParser.bulletins($0.data) } ?? []
            report.warnings = all.filter { $0.county == town.county && $0.isActive(at: now) }.map { w in
                let b = bulletins.first { $0.phenomenon == w.phenomenon && $0.significance == w.significance }
                    ?? bulletins.first { $0.title.hasPrefix(w.phenomenon) }
                return .init(warning: w, bulletin: b)
            }
        }

        // 空氣品質（環境部，台灣官方 AQI；不用其他國家的 AQI 代替）
        switch await aqi {
        case .missingKey: report.airMissingKey = true
        case .failed(let msg): report.problems.append("空氣品質：\(msg)")
        case .ok(let r):
            if r.isStale { report.isStale = true }
            if let list = try? parse("AQI", r, AirQualityParser.snapshots) {
                let near = list.compactMap { s -> WeatherReport.Air? in
                    guard s.aqi != nil, let c = s.coordinate else { return nil }
                    return .init(snapshot: s, distance: c.distance(to: coordinate))
                }.sorted { $0.distance < $1.distance }
                report.air = near.first.flatMap { $0.distance <= 25_000 ? $0 : nil }
                report.airNearby = Array(near.prefix(4))
            }
        }

        report.rain = await rainTask
        report.problems += report.rain?.problems ?? []
        return report
    }

    // MARK: - 現在

    private func resolveNow(_ report: inout WeatherReport, stations: [StationObservation], threeDay: TownshipForecast?,
                            om: OpenMeteo.Forecast?, now: Date, offline: Bool) {
        let here = report.coordinate
        var n = WeatherReport.Now()
        let omHour = om?.hour(at: now)
        let omSrc = Provenance(provider: .openMeteo, kind: .forecast, product: om?.model.label, time: om?.current?.time, resolution: "模型格點")

        if let m = StationPicker.nearest(stations, to: here, now: now, maxAge: offline ? .infinity : 90 * 60) {
            let s = m.station
            report.station = .init(name: s.name, distance: m.distance, observedAt: s.observedAt)
            let src = Provenance(provider: .cwa, kind: .observation, product: "測站觀測", stationName: s.name,
                                 stationDistance: m.distance, time: s.observedAt, resolution: "10 分鐘")
            n.temperature = s.temperature.map { Sourced($0, src) }
            n.humidity = s.humidity.map { Sourced($0, src) }
            n.windSpeed = Units.kmh(fromMS: s.windSpeed).map { Sourced($0, src) }
            n.windDirection = s.windDirection
            n.windGust = Units.kmh(fromMS: s.gust).map { Sourced($0, src) }
            n.stationPressure = s.pressure.map { Sourced($0, src) }
            n.rainToday = s.precipitationToday.map { Sourced($0, src) }
            if let t = s.temperature, let rh = s.humidity, let d = Thermo.dewPoint(temperature: t, humidity: rh) {
                var dsrc = src
                dsrc.kind = .derived
                n.dewPoint = Sourced(d, dsrc)
            }
            // 局屬站才有天氣描述、紫外線、能見度：10 公里內有就借用
            let manned = StationPicker.nearest(stations, to: here, now: now, maxAge: offline ? .infinity : 90 * 60,
                                               has: { $0.weather != nil || $0.uvIndex != nil || $0.visibility != nil })
            if let mm = manned {
                let ms = mm.station
                let msrc = Provenance(provider: .cwa, kind: .observation, product: "局屬氣象站", stationName: ms.name,
                                      stationDistance: mm.distance, time: ms.observedAt)
                if let w = s.weather ?? ms.weather, let c = Condition(cwaText: w) { n.condition = Sourced(c, msrc) }
                n.uvIndex = ms.uvIndex.map { Sourced($0, msrc) }
                n.visibility = ms.visibility.map { Sourced($0, msrc) }
            }
        } else if !stations.isEmpty {
            report.problems.append("10 公里內沒有最近 90 分鐘的測站觀測，現在的氣溫用模型估計")
        }

        // 測站沒有的：鄉鎮預報（官方）→ 模型
        if n.condition == nil, let p = threeDay?.period(at: now),
           let c = Condition(cwaText: p.weather) ?? Condition(cwaCode: p.weatherCode) {
            n.condition = Sourced(c, Provenance(provider: .cwa, kind: .forecast, product: "鄉鎮預報", time: threeDay?.issuedAt, resolution: "3 小時"))
        }
        if let t = threeDay, let p = ForecastDigest.nearestPoint(t, now: now, has: { $0.apparentTemperature != nil }),
           let a = p.apparentTemperature {
            n.apparentTemperature = Sourced(a, Provenance(provider: .cwa, kind: .forecast, product: "鄉鎮預報", time: t.issuedAt, resolution: "1 小時"))
        }
        if let c = om?.current {
            if n.temperature == nil { n.temperature = c.temperature.map { Sourced($0, omSrc) } }
            if n.apparentTemperature == nil { n.apparentTemperature = c.apparentTemperature.map { Sourced($0, omSrc) } }
            if n.humidity == nil { n.humidity = c.humidity.map { Sourced($0, omSrc) } }
            if n.windSpeed == nil {
                n.windSpeed = c.windSpeed.map { Sourced($0, omSrc) }
                n.windDirection = c.windDirection
            }
            if n.windGust == nil { n.windGust = c.windGust.map { Sourced($0, omSrc) } }
            if n.condition == nil, let cc = Condition(wmo: c.weatherCode) { n.condition = Sourced(cc, omSrc) }
            n.seaLevelPressure = c.pressureMSL.map { Sourced($0, omSrc) }
            n.cloudCover = c.cloudCover
        }
        if let h = omHour {
            if n.dewPoint == nil { n.dewPoint = h.dewPoint.map { Sourced($0, omSrc) } }
            if n.uvIndex == nil { n.uvIndex = h.uvIndex.map { Sourced($0, omSrc) } }
            if n.visibility == nil { n.visibility = h.visibility.map { Sourced($0 / 1000, omSrc) } }
            if n.cloudCover == nil { n.cloudCover = h.cloudCover }
        }
        report.now = n
    }

    // MARK: - 各來源

    private struct Outcome: Sendable {
        var result: Feed.Result?
        var problem: String?
    }

    /// CWA 整檔資料：S3 為主，有授權碼時 fileapi 備用。id 是 nil（不認得的縣市）就什麼都不做。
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

    private struct OMOutcome: Sendable {
        var forecast: OpenMeteo.Forecast?
        var problem: String?
    }

    /// Open-Meteo：座標取到小數兩位（約 1 公里）當快取鍵，30 分鐘內不重抓。
    private func fetchOpenMeteo(at c: Coordinate, model: OpenMeteo.Model, force: Bool, offline: Bool) async -> OMOutcome {
        let key = String(format: "open-meteo-%.2f-%.2f-%@.json", c.latitude, c.longitude, model.rawValue)
        let rounded = Coordinate(latitude: (c.latitude * 100).rounded() / 100, longitude: (c.longitude * 100).rounded() / 100)
        let result: Feed.Result?
        var problem: String?
        if offline {
            result = await Feed.shared.cached(key)
        } else {
            do {
                let r = try await Feed.shared.get(key, primary: OpenMeteo.url(at: rounded, model: model), maxAge: 30 * 60, force: force)
                if let e = r.error { problem = "Open-Meteo：\(e)（顯示上次的資料）" }
                result = r
            } catch {
                return OMOutcome(problem: "Open-Meteo：\(Net.describe(error))")
            }
        }
        guard let result else { return OMOutcome(problem: problem) }
        do {
            let f = try parse(key, result) { try OpenMeteo.parse($0, model: model) }
            return OMOutcome(forecast: f, problem: problem)
        } catch OpenMeteo.ParseError.apiError(let reason) {
            return OMOutcome(problem: "Open-Meteo：\(reason)")
        } catch {
            return OMOutcome(problem: "Open-Meteo：資料格式跟預期不同")
        }
    }

    private func nowcast(place: Place, at c: Coordinate, now: Date, force: Bool, offline: Bool) async -> RainService.Output? {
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
