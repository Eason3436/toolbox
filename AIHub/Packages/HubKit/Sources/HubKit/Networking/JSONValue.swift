import Foundation

/// 結構未知的 JSON（快照的 sources、requirements、偏好的未來欄位）。
/// 只當資料顯示，不當指令執行。
public enum JSONValue: Sendable, Hashable, Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .number(let value) where value.rounded() == value && abs(value) < 1e15:
            return Int(value)
        case .string(let value):
            return Int(value)
        default:
            return nil
        }
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public subscript(key: String) -> JSONValue? {
        objectValue?[key]
    }
}

// MARK: - 安全的文字描述

extension JSONValue {
    /// 給畫面用的純文字描述。物件依常見欄位（title／name／text／url）組合，
    /// 其餘欄位以「鍵：值」列出；不解析 HTML、不執行任何內容。
    public var displayText: String {
        switch self {
        case .string(let value):
            return value
        case .number(let value):
            if value.rounded() == value && abs(value) < 1e15 {
                return String(Int(value))
            }
            return String(value)
        case .bool(let value):
            return value ? "是" : "否"
        case .null:
            return "（空白）"
        case .array(let values):
            return values.map(\.displayText).joined(separator: "、")
        case .object(let object):
            let preferred = ["title", "name", "label", "text", "description", "note"]
            let headline = preferred.lazy.compactMap { object[$0]?.stringValue }.first { !$0.isEmpty }
            let link = Self.linkKeys.lazy.compactMap { object[$0]?.stringValue }.first
            switch (headline, link) {
            case let (title?, url?): return "\(title)（\(url)）"
            case let (title?, nil): return title
            case let (nil, url?): return url
            case (nil, nil):
                return object.keys.sorted().map { key in
                    "\(key)：\(object[key]!.displayText)"
                }.joined(separator: "\n")
            }
        }
    }

    static let linkKeys = ["url", "href", "link", "source_url"]

    /// 只接受 http／https 的外部連結；其他 scheme（javascript:、file:、自訂 scheme）一律不當成連結。
    public var safeExternalURL: URL? {
        let candidate: String?
        switch self {
        case .string(let value): candidate = value
        case .object(let object): candidate = Self.linkKeys.lazy.compactMap { object[$0]?.stringValue }.first
        default: candidate = nil
        }
        return candidate.flatMap(SafeLink.url(from:))
    }
}

public enum SafeLink {
    /// 只回傳 http／https、有 host 的網址。
    public static func url(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2048,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil
        else { return nil }
        return components.url
    }
}
