import AtmosCore
import Foundation
import Observation

/// 一個地點：目前位置（GPS），或使用者加的鄉鎮。
struct Place: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case current, town }

    var id: String
    var kind: Kind
    /// 鄉鎮代碼（目前位置：上次定位到的鄉鎮）。
    var geocode: String?
    /// 目前位置的座標（WGS84）；鄉鎮用代表點。
    var latitude: Double?
    var longitude: Double?
    var locatedAt: Date?

    static let current = Place(id: "current", kind: .current)

    static func town(_ t: Town) -> Place {
        Place(id: "town-" + t.geocode, kind: .town, geocode: t.geocode)
    }

    var town: Town? { geocode.flatMap(TownDirectory.town(geocode:)) }

    /// 算雨、挑測站用的座標：GPS 優先，沒有就鄉鎮代表點。
    var coordinate: Coordinate? {
        if let latitude, let longitude { return Coordinate(latitude: latitude, longitude: longitude) }
        return town?.coordinate
    }

    var title: String {
        switch kind {
        case .current: town?.town ?? "目前位置"
        case .town: town?.town ?? "未知地點"
        }
    }

    var subtitle: String {
        switch kind {
        case .current: town.map { "目前位置 · \($0.county)" } ?? "目前位置"
        case .town: town?.county ?? ""
        }
    }
}

/// 地點清單，存在 Application Support/Atmos/places.json（不用 SwiftData 的預設 store）。
@MainActor
@Observable
final class PlaceStore {
    static let shared = PlaceStore()

    private(set) var places: [Place] = []
    var selectedID: String = Place.current.id {
        didSet { UserDefaults.standard.set(selectedID, forKey: "places.selected") }
    }

    private let file: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Atmos", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("places.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([Place].self, from: data), !list.isEmpty {
            places = list
        } else {
            places = [.current]
        }
        if !places.contains(where: { $0.kind == .current }) { places.insert(.current, at: 0) }
        selectedID = UserDefaults.standard.string(forKey: "places.selected") ?? Place.current.id
        if !places.contains(where: { $0.id == selectedID }) { selectedID = places[0].id }
    }

    var selected: Place { places.first { $0.id == selectedID } ?? places[0] }

    func add(_ town: Town) {
        let p = Place.town(town)
        if !places.contains(where: { $0.id == p.id }) {
            places.append(p)
            save()
        }
        selectedID = p.id
    }

    func remove(at offsets: IndexSet) {
        // 目前位置不能刪
        let ids = offsets.map { places[$0] }.filter { $0.kind != .current }.map(\.id)
        places.removeAll { ids.contains($0.id) }
        if !places.contains(where: { $0.id == selectedID }) { selectedID = places[0].id }
        save()
    }

    func move(from: IndexSet, to: Int) {
        places.move(fromOffsets: from, toOffset: to)
        save()
    }

    func updateCurrent(town: Town?, coordinate: Coordinate) {
        guard let i = places.firstIndex(where: { $0.kind == .current }) else { return }
        places[i].geocode = town?.geocode
        places[i].latitude = coordinate.latitude
        places[i].longitude = coordinate.longitude
        places[i].locatedAt = Date()
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(places) { try? data.write(to: file, options: .atomic) }
    }
}
