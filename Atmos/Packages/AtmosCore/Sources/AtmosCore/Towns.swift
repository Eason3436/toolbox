import Foundation

/// 全台 368 個鄉鎮市區（CWA 鄉鎮預報的地點與代表點座標，2026-12-10 從 F-D0047 各縣市檔整理）。
public struct Town: Sendable, Hashable, Codable, Identifiable {
    public var county: String
    public var town: String
    public var geocode: String
    public var lat: Double
    public var lon: Double

    public var id: String { geocode }
    public var coordinate: Coordinate { Coordinate(latitude: lat, longitude: lon) }
    public var fullName: String { county + town }
}

public enum TownDirectory {
    public static let all: [Town] = {
        guard let url = Bundle.module.url(forResource: "towns", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([Town].self, from: data) else { return [] }
        return list
    }()

    static func normalize(_ s: String) -> String {
        s.replacingOccurrences(of: "台", with: "臺").trimmingCharacters(in: .whitespaces)
    }

    public static func town(geocode: String) -> Town? { all.first { $0.geocode == geocode } }

    /// 用名稱找（反向地理編碼的結果）；「台」「臺」都可以。
    public static func named(county: String, town: String) -> Town? {
        let c = normalize(county), t = normalize(town)
        return all.first { $0.county == c && $0.town == t }
    }

    /// 最近的鄉鎮代表點（邊界附近可能選到隔壁鄉鎮，App 會先用反向地理編碼的名稱）。
    public static func nearest(to c: Coordinate, maxDistance: Double = 40_000) -> Town? {
        let best = all.min { $0.coordinate.distance(to: c) < $1.coordinate.distance(to: c) }
        guard let best, best.coordinate.distance(to: c) <= maxDistance else { return nil }
        return best
    }

    /// 搜尋（縣市或鄉鎮名稱包含關鍵字）。
    public static func search(_ text: String) -> [Town] {
        let q = normalize(text)
        guard !q.isEmpty else { return all }
        return all.filter { $0.fullName.contains(q) }
    }
}
