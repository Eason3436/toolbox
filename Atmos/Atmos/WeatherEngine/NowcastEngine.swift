import AtmosCore
import Foundation

/// Nowcast Engine：接下來一小時的雨。雷達回波（Range 只抓附近）→ 移動向量 → 外延 → RainEngine。
/// 首頁的降雨卡、雷達摘要、即時動態、小工具、通知都用這裡的同一份結果（docs/NOWCAST_ENGINE.md）。
actor RainService {
    static let shared = RainService()

    /// 半徑 40 格（約 50 公里）：移動向量最多找 18 格，外延 60 分鐘要看到上游。
    private let radius = 40
    private var history: [String: GridSlice] = [:]       // 歷史檔不會變，存起來
    private var latest: [GridCell: (slice: GridSlice, at: Date)] = [:]
    private let engine = RainEngine()

    struct Output: Sendable {
        var forecast: RainForecast
        var motion: MotionVector?
        var gaugeName: String?
        var gaugeDistance: Double?
        var problems: [String]
        /// 這次用的雷達回波（使用者附近約 ±0.5°），首頁雷達摘要直接畫它，不用另外下載。
        var radar: GridSlice?
    }

    func forecast(placeID: String, at c: Coordinate, now: Date = Date(), force: Bool = false) async -> Output {
        var problems: [String] = []
        var input = RainInputs(now: now)
        var motion: MotionVector?
        var radarSlice: GridSlice?

        // 雷達
        if let cell = GridSpec.radar.cell(containing: c) {
            let window = GridSpec.radar.window(around: cell, radius: radius)
            do {
                let current = try await currentRadar(cell: cell, window: window, force: force)
                input.radarTime = current.dateTime
                radarSlice = current
                if let previous = try? await radarHistory(at: current.dateTime.addingTimeInterval(-30 * 60), window: window) {
                    motion = Nowcaster.motion(previous: previous, current: current, minutesApart: 30)
                } else {
                    problems.append("找不到 30 分鐘前的雷達圖，用不動的雨區估計")
                }
                input.motion = motion
                input.reflectivity = Nowcaster.reflectivitySeries(current: current, motion: motion, at: cell)
            } catch {
                problems.append("雷達：\(Net.describe(error))")
            }
        } else {
            problems.append("不在雷達範圍內")
        }

        // CWA 未來 1 小時累積雨量（只有一個數字，不是逐分鐘）
        if let cell = GridSpec.rainfall.cell(containing: c) {
            let window = GridSpec.rainfall.window(around: cell, radius: 0)
            if let r = try? await GridReader.read(.rainfallForecast1h, url: Endpoints.s3("Forecast/F-B0046-001.json"), window: window) {
                input.qpf1h = r.0[cell]
                input.qpfTime = r.0.dateTime
            }
        }

        // 雨量站：只有附近有回波、或狀態不是無雨時才抓（整檔 1.7 MB）
        let stored = Self.loadMemory(placeID)
        // 同一張雷達圖重算（例如連續下拉更新）要從同一個起點算，否則遲滯的次數會被灌水
        let sameFrame = stored.radarTime != nil && stored.radarTime == (input.radarTime ?? input.qpfTime)
        var memory = sameFrame ? stored.before : stored.after
        let echoNearby = (input.reflectivity.compactMap { $0 }.max() ?? 0) >= ReflectivityRain.minimumDBZ
        var gaugeName: String?, gaugeDistance: Double?
        if echoNearby || ![RainState.dry, .unknown].contains(memory.state),
           let r = try? await Feed.shared.get("O-A0002-001.json", primary: Endpoints.s3("Observation/O-A0002-001.json"),
                                              fallback: nil, maxAge: 9 * 60),
           let gauges = try? StationParser.rainGauges(r.data),
           let m = StationPicker.nearestGauge(gauges, to: c, now: now) {
            input.gauge10Min = m.station.past10Min
            input.gaugeTime = m.station.observedAt
            gaugeName = m.station.name
            gaugeDistance = m.distance
        }

        let before = memory
        let f = engine.evaluate(input, memory: &memory)
        Self.saveMemory(StoredMemory(before: before, after: memory, radarTime: input.radarTime ?? input.qpfTime), placeID)
        return Output(forecast: f, motion: motion, gaugeName: gaugeName, gaugeDistance: gaugeDistance, problems: problems, radar: radarSlice)
    }

    private func currentRadar(cell: GridCell, window: GridWindow, force: Bool) async throws -> GridSlice {
        // 雷達每 10 分鐘一張：4 分鐘內抓過就不再抓
        if !force, let hit = latest[cell], Date().timeIntervalSince(hit.at) < 4 * 60 { return hit.slice }
        let (slice, _) = try await GridReader.read(.radarReflectivity, url: Endpoints.s3("Observation/O-A0059-001.json"), window: window)
        latest[cell] = (slice, Date())
        return slice
    }

    private func radarHistory(at date: Date, window: GridWindow) async throws -> GridSlice {
        let key = "\(Int(date.timeIntervalSince1970))-\(window.x0)-\(window.y0)-\(window.width)-\(window.height)"
        if let hit = history[key] { return hit }
        let (slice, _) = try await GridReader.read(.radarReflectivity, url: Endpoints.radarHistory(at: date), window: window, headerLength: 4096)
        if history.count > 12 { history.removeAll() }
        history[key] = slice
        return slice
    }

    // MARK: - 狀態機記憶（每個地點一份）

    private struct StoredMemory: Codable {
        var before = RainMemory()
        var after = RainMemory()
        var radarTime: Date?
    }

    private static func loadMemory(_ id: String) -> StoredMemory {
        guard let data = UserDefaults.standard.data(forKey: "rain.memory.\(id)"),
              let m = try? JSONDecoder().decode(StoredMemory.self, from: data) else { return StoredMemory() }
        return m
    }

    private static func saveMemory(_ m: StoredMemory, _ id: String) {
        if let data = try? JSONEncoder().encode(m) { UserDefaults.standard.set(data, forKey: "rain.memory.\(id)") }
    }
}
