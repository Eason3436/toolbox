import AtmosCore
import Foundation
import WidgetKit

/// 桌面／鎖定畫面小工具：Atmos 在 LiveContainer 裡不能帶自己的小工具，
/// 由 LiveContainer 的通用小工具畫，這裡寫 LCWidgetSnapshot 到 LiveContainer 的 App Group。
/// 降雨的部分照時間預先排好（雨開始、雨停的時間點換文字），過了預報範圍就只剩氣溫。
enum WidgetPublisher {
    @MainActor
    static func publish(_ r: WeatherReport, now: Date = Date()) {
        guard let group = LiveContainerBridge.appGroupURL, let bundleID = Bundle.main.bundleIdentifier else { return }
        let snapshot = LCWidgetSnapshot(
            appName: "Atmos",
            bundleName: LiveContainerBridge.bundleName,
            containerName: LiveContainerBridge.containerName,
            lcScheme: LiveContainerBridge.urlScheme,
            openURL: "atmos://today",
            systemImage: r.symbol,
            tintHex: RainActivity.rainBlue,
            updatedAt: now,
            entries: entries(r, now: now))
        let folder = group.appendingPathComponent(LCWidgetSnapshot.folderName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try LCWidgetSnapshot.encoder.encode(snapshot).write(to: folder.appendingPathComponent("\(bundleID).json"), options: .atomic)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // 小工具只是順便，失敗不影響 App
        }
    }

    static func entries(_ r: WeatherReport, now: Date) -> [LCWidgetSnapshot.Entry] {
        let place = r.town?.town ?? "目前位置"
        let temp = Fmt.temp(r.now.temperature?.value)
        let range: String? = {
            guard let hi = r.todayHigh?.value, let lo = r.todayLow?.value else { return nil }
            return "\(Fmt.temp(hi)) / \(Fmt.temp(lo))"
        }()
        let observed = r.now.temperature?.source.time ?? r.generatedAt
        func entry(at date: Date, rainLine: String?) -> LCWidgetSnapshot.Entry {
            LCWidgetSnapshot.Entry(
                date: date, value: temp,
                caption: [place, r.condition?.label].compactMap { $0 }.joined(separator: " "),
                subtitle: rainLine ?? range,
                details: [range, r.air.flatMap { a in a.snapshot.aqi.map { "AQI \($0) \(a.snapshot.category?.label ?? "")" } },
                          "更新 \(observed.formatted(date: .omitted, time: .shortened))"].compactMap { $0 },
                progress: nil)
        }
        var list = [entry(at: now, rainLine: r.rain.map { RainSummary.make($0.forecast, now: now).headline })]
        // 雨的狀態在預報範圍內會改變：在每 10 分鐘的時間點重算文字（不重算預報，只換「還有幾分鐘」）
        if let f = r.rain?.forecast, f.resolutionMinutes == 10, f.state != .dry {
            var t = now.addingTimeInterval(10 * 60)
            while t < f.validUntil {
                list.append(entry(at: t, rainLine: RainSummary.make(f, now: t).headline))
                t = t.addingTimeInterval(10 * 60)
            }
            // 預報範圍外：不知道，不寫雨
            list.append(entry(at: f.validUntil, rainLine: nil))
        }
        return list
    }
}
