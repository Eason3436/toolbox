import Foundation

/// 縣市的天氣警特報（W-C0033-001）。內容以官方文字為準，App 只整理、不改寫。
public struct WeatherWarning: Sendable, Equatable {
    public var county: String
    public var geocode: String
    public var phenomenon: String           // 大雨、豪雨、陸上強風…
    public var significance: String         // 特報、警報…
    public var validFrom: Date?
    public var validUntil: Date?
    /// 影響區域（平地、山區、北海岸…）；空陣列＝全縣市。
    public var areas: [String]

    public var title: String { phenomenon + significance }

    public func isActive(at date: Date) -> Bool {
        (validFrom.map { $0 <= date } ?? true) && (validUntil.map { date < $0 } ?? true)
    }
}

public enum WarningParser {
    public static func countyWarnings(_ data: Data) throws -> [WeatherWarning] {
        let root = try JSONTree.object(data)
        guard let locations = JSONTree.path(root, "cwaopendata", "dataset", "location") else {
            throw CWAParseError.unexpectedShape("cwaopendata.dataset.location")
        }
        var out: [WeatherWarning] = []
        for loc in JSONTree.list(locations) {
            let county = loc["locationName"] as? String ?? ""
            let geocode = loc["geocode"] as? String ?? ""
            for h in JSONTree.list(JSONTree.path(loc, "hazardConditions", "hazards")) {
                guard let phenomenon = JSONTree.path(h, "info", "phenomena") as? String else { continue }
                let areas = JSONTree.list(JSONTree.path(h, "hazard", "info", "affectedAreas", "location"))
                    .compactMap { $0["locationName"] as? String }
                out.append(WeatherWarning(
                    county: county, geocode: geocode, phenomenon: phenomenon,
                    significance: JSONTree.path(h, "info", "significance") as? String ?? "",
                    validFrom: (JSONTree.path(h, "validTime", "startTime") as? String).flatMap(Taipei.parse),
                    validUntil: (JSONTree.path(h, "validTime", "endTime") as? String).flatMap(Taipei.parse),
                    areas: areas))
            }
        }
        return out
    }
}
