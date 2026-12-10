import AtmosCore
import CoreLocation
import Foundation
import Observation

/// 畫面的狀態：每個地點一份報告，打開 App／回到前景／下拉時更新。
/// 沒有推播伺服器（路線 B），所以前景時每 5 分鐘自己更新一次（雷達 10 分鐘一張）。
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

    var preference: SourcePreference = SourcePreference(rawValue: UserDefaults.standard.string(forKey: "source.preference") ?? "") ?? .smart {
        didSet {
            UserDefaults.standard.set(preference.rawValue, forKey: "source.preference")
            Task { await refresh(force: false, reloadAll: true) }
        }
    }

    /// CI 截圖、Preview 用的示範情境（只有用啟動參數 `-AtmosDemo <情境>` 才會出現）。
    let demo: DemoScenario? = DemoScenario.fromLaunchArguments

    let radar = RadarController()

    private let places = PlaceStore.shared
    private var lastLocated: Date?
    private var ticker: Task<Void, Never>?

    func report(for place: Place) -> WeatherReport? { reports[place.id] }

    private var lastActivated: Date?

    /// App 回到前景（scenePhase 變 active，或第一次出現時；兩個可能同時來，2 秒內只做一次）。
    func becameActive() {
        if let lastActivated, Date().timeIntervalSince(lastActivated) < 2 { return }
        lastActivated = Date()
        if let demo {
            for p in places.places { reports[p.id] = demo.report(for: p) }
            return
        }
        Task {
            // 先畫上次的資料，再上網
            for p in places.places where reports[p.id] == nil && p.coordinate != nil {
                reports[p.id] = await WeatherRepository.shared.report(for: p, keys: Keys.shared.snapshot, preference: preference, offline: true)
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

    /// 更新選取的地點、相鄰的地點（左右滑就看得到）、目前位置（即時動態跟著目前位置）。
    func refresh(force: Bool = false, reloadAll: Bool = false) async {
        guard demo == nil else { return }
        await locateIfNeeded(force: force)
        let list = places.places
        let i = list.firstIndex { $0.id == places.selectedID } ?? 0
        var targets: [Place] = reloadAll ? list : [list[i]]
        if !reloadAll {
            if i > 0 { targets.append(list[i - 1]) }
            if i + 1 < list.count { targets.append(list[i + 1]) }
            if let current = list.first(where: { $0.kind == .current }), !targets.contains(current) { targets.append(current) }
        }
        // 沒有座標（還沒定位成功）的目前位置不算：不拿別的地方的資料充數
        targets = targets.filter { $0.coordinate != nil }
        await withTaskGroup(of: Void.self) { group in
            for p in targets {
                group.addTask { await self.load(p, force: force) }
            }
        }
        syncLiveActivity()
        if let r = reports[Place.current.id] ?? reports[places.selectedID] {
            WidgetPublisher.publish(r)
            Notifier.shared.sync(r)
        }
    }

    /// 換頁到別的地點：沒有報告就馬上抓。
    func selectionChanged() {
        guard demo == nil else { return }
        let p = places.selected
        guard p.coordinate != nil else { return }
        Task {
            if reports[p.id] == nil {
                reports[p.id] = await WeatherRepository.shared.report(for: p, keys: Keys.shared.snapshot, preference: preference, offline: true)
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
        reports[p.id] = await WeatherRepository.shared.report(for: p, keys: Keys.shared.snapshot, preference: preference, force: force)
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
        let r = (current?.coordinate != nil ? current.flatMap { reports[$0.id] } : nil) ?? reports[places.selectedID]
        RainActivity.shared.sync(r?.rain?.forecast, placeName: r?.town?.town ?? "目前位置", enabled: liveActivityEnabled)
    }

    func handle(url: URL) {
        // atmos://today：從即時動態、小工具點進來，回到目前位置
        if url.host == "today" { places.selectedID = Place.current.id }
    }
}
