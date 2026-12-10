import Foundation

/// 縣市的天氣警特報（W-C0033-001）。內容以官方文字為準，App 只整理、不改寫。
public struct WeatherWarning: Sendable, Equatable {
    public init(county: String, geocode: String, phenomenon: String, significance: String,
                validFrom: Date?, validUntil: Date?, areas: [String]) {
        self.county = county
        self.geocode = geocode
        self.phenomenon = phenomenon
        self.significance = significance
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.areas = areas
    }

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

/// 警特報全文（W-C0033-002）：每一則有官方的完整說明、發布與有效時間、影響範圍。
/// App 只照原文顯示，不改寫、不摘要。
public struct WarningBulletin: Sendable, Equatable, Identifiable {
    public init(title: String, phenomenon: String, significance: String, issuedAt: Date?, updatedAt: Date?,
                validFrom: Date?, validUntil: Date?, text: String, areas: [String]) {
        self.title = title
        self.phenomenon = phenomenon
        self.significance = significance
        self.issuedAt = issuedAt
        self.updatedAt = updatedAt
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.text = text
        self.areas = areas
    }

    public var title: String               // 「大雨特報」
    public var phenomenon: String          // 「大雨」
    public var significance: String        // 「特報」
    public var issuedAt: Date?
    public var updatedAt: Date?
    public var validFrom: Date?
    public var validUntil: Date?
    public var text: String
    public var areas: [String]
    public var issuer: String { "中央氣象署" }

    public var id: String { title + (issuedAt.map { "\($0.timeIntervalSince1970)" } ?? "") }

    public func isActive(at date: Date) -> Bool {
        (validFrom.map { $0 <= date } ?? true) && (validUntil.map { date < $0 } ?? true)
    }

    /// 是不是包含這個縣市（影響範圍寫縣市名，或「北海岸」「恆春半島」這種地區）。
    public func affects(county: String) -> Bool {
        let c = county.replacingOccurrences(of: "台", with: "臺")
        if areas.contains(where: { $0.replacingOccurrences(of: "台", with: "臺") == c }) { return true }
        return areas.contains { WarningBulletin.subAreas[$0]?.contains(c) ?? false }
    }

    /// CWA 警特報裡出現的次地區 → 所屬縣市。
    static let subAreas: [String: [String]] = [
        "北海岸": ["新北市", "基隆市"], "恆春半島": ["屏東縣"], "蘭嶼綠島": ["臺東縣"], "蘭嶼": ["臺東縣"],
        "綠島": ["臺東縣"], "馬祖": ["連江縣"], "金門": ["金門縣"], "澎湖": ["澎湖縣"],
        "大臺北": ["臺北市", "新北市"], "宜蘭山區": ["宜蘭縣"], "花蓮山區": ["花蓮縣"],
    ]
}

extension WarningParser {
    public static func bulletins(_ data: Data) throws -> [WarningBulletin] {
        let root = try JSONTree.object(data)
        guard let ds = JSONTree.path(root, "cwaopendata", "dataset") else {
            throw CWAParseError.unexpectedShape("cwaopendata.dataset")
        }
        return JSONTree.list(ds).compactMap { d in
            let info = d["datasetInfo"] as? [String: Any] ?? [:]
            guard let title = info["datasetDescription"] as? String else { return nil }
            let text = JSONTree.list(JSONTree.path(d, "contents", "content"))
                .compactMap { $0["contentText"] as? String }.joined(separator: "\n\n")
            let hazards = JSONTree.list(JSONTree.path(d, "hazardConditions", "hazards", "hazard"))
            let hinfo = hazards.first?["info"] as? [String: Any] ?? [:]
            let areas = hazards.flatMap { h in
                JSONTree.list(JSONTree.path(h, "info", "affectedAreas", "location")).compactMap { $0["locationName"] as? String }
            }
            return WarningBulletin(
                title: title,
                phenomenon: hinfo["phenomena"] as? String ?? title,
                significance: hinfo["significance"] as? String ?? "",
                issuedAt: (info["issueTime"] as? String).flatMap(Taipei.parse),
                updatedAt: (info["update"] as? String).flatMap(Taipei.parse),
                validFrom: (JSONTree.path(info, "validTime", "startTime") as? String).flatMap(Taipei.parse),
                validUntil: (JSONTree.path(info, "validTime", "endTime") as? String).flatMap(Taipei.parse),
                text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                areas: areas)
        }
    }
}
