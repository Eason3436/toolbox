import Foundation

/// 原樣保存 Notion 回傳的 JSON。區塊的原始資料存成這個，App 不認得的欄位和區塊類型也不會遺失。
enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n):
            // 整數就寫成整數，避免 1 變成 1.0
            if n.rounded() == n, abs(n) < 9_007_199_254_740_992 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var string: String? { if case .string(let s) = self { return s }; return nil }
    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    var double: Double? { if case .number(let n) = self { return n }; return nil }
    var int: Int? { double.map { Int($0) } }
    var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    var isNull: Bool { if case .null = self { return true }; return false }

    func encoded() -> Data {
        (try? JSONEncoder.notion.encode(self)) ?? Data("null".utf8)
    }

    static func decode(_ data: Data) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: data)
    }
}

extension JSONEncoder {
    static let notion: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()
}

/// Notion 的時間字串（ISO 8601，可能有毫秒）
enum NotionDate {
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    nonisolated(unsafe) private static let dayOnly: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        // 只有日期時用本地時區，不然在 UTC 以西會變成前一天
        f.timeZone = .current
        return f
    }()

    static func parse(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        return fractional.date(from: string) ?? plain.date(from: string) ?? dayOnly.date(from: string)
    }

    /// 只有日期（沒有時間）的字串，例如 "2026-12-09"
    static func isDateOnly(_ string: String) -> Bool { string.count == 10 }

    static func string(_ date: Date) -> String { fractional.string(from: date) }
}

/// Notion ID 統一成小寫、有連字號的 UUID，比對時才不會因為格式不同而對不上
enum NotionID {
    /// 還沒送到 Notion 的新區塊／新頁面用的暫時 ID
    static let localPrefix = "local-"

    static func makeLocal() -> String { localPrefix + UUID().uuidString.lowercased() }

    static func isLocal(_ id: String?) -> Bool { id?.hasPrefix(localPrefix) ?? false }

    static func normalize(_ raw: String) -> String {
        if raw.hasPrefix(localPrefix) { return raw }
        let hex = raw.lowercased().filter { $0.isHexDigit }
        guard hex.count == 32 else { return raw.lowercased() }
        let chars = Array(hex)
        func part(_ a: Int, _ b: Int) -> String { String(chars[a..<b]) }
        return [part(0, 8), part(8, 12), part(12, 16), part(16, 20), part(20, 32)].joined(separator: "-")
    }

    /// 從 Notion 網址或貼上的字串取出頁面 ID
    static func fromURLOrID(_ text: String) -> String? {
        let candidates = text.split(whereSeparator: { !$0.isHexDigit && $0 != "-" })
        for candidate in candidates.reversed() {
            let hex = candidate.filter { $0.isHexDigit }
            if hex.count == 32 { return normalize(String(hex)) }
            if hex.count > 32 { return normalize(String(hex.suffix(32))) }
        }
        return nil
    }
}
