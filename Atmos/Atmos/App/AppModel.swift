import AtmosCore
import CoreLocation
import Foundation
import Observation

/// 畫面的狀態：每個地點一份報告，打開 App／回到前景／下拉時更新。
/// 沒有推播伺服器，所以前景時每 5 分鐘自己更新一次（雷達 10 分鐘一張）。
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var reports: [String: WeatherReport] = [:]
    private(set) var loading: Set<String> = []
    private(set) var locationDenied = false

    var liveActivityEnabled: Bool = UserDefaults.standard.object(forKey: "liveActivity.enabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(liveActivityEnabled, forKey: "liveActivity.enabled")
            syncLiveActivity()
        }
    }

    private let places = PlaceStore.shared
    private var lastLocated: Date?
    private var ticker: Task<Void, Never>?

    func report(for place: Place) -> WeatherReport? { reports[place.id] }

    /// App 回到前景。
    func becameActive() {
        Task {
            // 先畫上次的資料，再上網
            for p in places.places where reports[p.id] == nil && p.coordinate != nil {
                reports[p.id] = await WeatherService.shared.report(for: p, keys: Keys.shared.snapshot, offline: true)
            }
            await refresh()
        }
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                guard !Task.isCancelled else { return }
                await self?.refresh()
            }
        }
    }

    func resignActive() {
        ticker?.cancel()
        ticker = nil
    }

    /// 更新選取的地點；目前位置另外也更新（即時動態跟著目前位置）。
    func refresh(force: Bool = false) async {
        await locateIfNeeded(force: force)
        // 沒有座標（還沒定位成功）的目前位置不算：不拿別的地方的資料充數
        var targets = places.selected.coordinate == nil ? [] : [places.selected]
        if let current = places.places.first(where: { $0.kind == .current }), current.id != places.selected.id,
           current.coordinate != nil {
            targets.append(current)
        }
        await withTaskGroup(of: Void.self) { group in
            for p in targets {
                group.addTask { await self.load(p, force: force) }
            }
        }
        syncLiveActivity()
        if let r = reports[Place.current.id] ?? reports[places.selected.id] { WidgetPublisher.publish(r) }
    }

    /// 選了別的地點：沒有報告就馬上抓。
    func selectionChanged() {
        let p = places.selected
        guard p.coordinate != nil else { return }
        Task {
            if reports[p.id] == nil {
                reports[p.id] = await WeatherService.shared.report(for: p, keys: Keys.shared.snapshot, offline: true)
            }
            await load(p, force: false)
        }
    }

    func load(_ place: Place, force: Bool) async {
        guard !loading.contains(place.id) else { return }
        loading.insert(place.id)
        defer { loading.remove(place.id) }
        // 地點可能剛被定位更新：拿最新的
        let p = places.places.first { $0.id == place.id } ?? place
        reports[p.id] = await WeatherService.shared.report(for: p, keys: Keys.shared.snapshot, force: force)
    }

    private func locateIfNeeded(force: Bool) async {
        if !force, let lastLocated, Date().timeIntervalSince(lastLocated) < 120 { return }
        guard let loc = await Locator.shared.locate() else {
            locationDenied = Locator.shared.isDenied
            return
        }
        locationDenied = false
        lastLocated = Date()
        let c = Coordinate(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        let old = places.places.first { $0.kind == .current }
        // 移動不到 300 公尺就不重新查鄉鎮
        if let o = old?.coordinate, old?.geocode != nil, o.distance(to: c) < 300 {
            places.updateCurrent(town: old?.town, coordinate: c)
            return
        }
        let town = await Locator.shared.town(for: loc)
        places.updateCurrent(town: town, coordinate: c)
    }

    private func syncLiveActivity() {
        let current = places.places.first { $0.kind == .current }
        let r = (current?.coordinate != nil ? current.flatMap { reports[$0.id] } : nil) ?? reports[places.selected.id]
        RainActivity.shared.sync(r?.rain?.forecast, placeName: r?.town?.town ?? "目前位置", enabled: liveActivityEnabled)
    }

    func handle(url: URL) {
        // atmos://today：從即時動態、小工具點進來，回到今日頁
        if url.host == "today" { places.selectedID = Place.current.id }
    }
}
