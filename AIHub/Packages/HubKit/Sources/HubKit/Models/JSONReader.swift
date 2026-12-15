import Foundation

/// 讀取結構不固定的 JSON 物件（記憶、圖譜、共用任務的回應）。
/// 同一個值可能用不同欄位名稱，依序試；缺少、null、型別不符都回傳 nil，不讓單一欄位拖垮整份回應。
struct JSONReader: Sendable {
    let object: [String: JSONValue]

    init(_ object: [String: JSONValue]) {
        self.object = object
    }

    init?(_ value: JSONValue?) {
        guard let object = value?.objectValue else { return nil }
        self.object = object
    }

    /// 第一個存在而且不是 null 的值。
    func value(_ keys: String...) -> JSONValue? {
        value(in: keys)
    }

    func value(in keys: [String]) -> JSONValue? {
        for key in keys {
            if let value = object[key], !value.isNull { return value }
        }
        return nil
    }

    func has(_ key: String) -> Bool {
        object[key] != nil
    }

    /// 字串（數字也轉成文字）；空白字串回傳 nil。
    func string(_ keys: String...) -> String? {
        string(in: keys)
    }

    func string(in keys: [String]) -> String? {
        for key in keys {
            if let text = Self.text(object[key]) { return text }
        }
        return nil
    }

    func int(_ keys: String...) -> Int? {
        for key in keys {
            if let value = object[key]?.intValue { return value }
        }
        return nil
    }

    func double(_ keys: String...) -> Double? {
        for key in keys {
            switch object[key] {
            case .number(let value)?: return value
            case .string(let value)?: if let number = Double(value) { return number }
            default: continue
            }
        }
        return nil
    }

    func bool(_ keys: String...) -> Bool? {
        for key in keys {
            if let value = Self.bool(object[key]) { return value }
        }
        return nil
    }

    func date(_ keys: String...) -> Date? {
        for key in keys {
            if let raw = object[key]?.stringValue, let date = HubDate.parse(raw) { return date }
        }
        return nil
    }

    func reader(_ keys: String...) -> JSONReader? {
        for key in keys {
            if let reader = JSONReader(object[key]) { return reader }
        }
        return nil
    }

    func array(_ keys: String...) -> [JSONValue]? {
        for key in keys {
            if let array = object[key]?.arrayValue { return array }
        }
        return nil
    }

    // MARK: - 單一值

    static func text(_ value: JSONValue?) -> String? {
        switch value {
        case .string(let string)?:
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : string
        case .number?:
            return value?.displayText
        default:
            return nil
        }
    }

    static func bool(_ value: JSONValue?) -> Bool? {
        switch value {
        case .bool(let bool)?: return bool
        case .string(let string)?:
            switch string.lowercased() {
            case "true", "t", "1", "yes": return true
            case "false", "f", "0", "no": return false
            default: return nil
            }
        case .number(let number)?: return number != 0
        default: return nil
        }
    }

    /// 解出整份物件；不是物件時丟出解碼錯誤。
    static func root(from decoder: any Decoder, expecting description: String) throws -> JSONReader {
        let value = try decoder.singleValueContainer().decode(JSONValue.self)
        guard let reader = JSONReader(value) else {
            throw DecodingError.typeMismatch(JSONValue.self, .init(codingPath: decoder.codingPath, debugDescription: "\(description) is not an object"))
        }
        return reader
    }
}

/// 寫入（新增、修改、封存、還原、關聯、重新開放任務）的回應。
/// 只確認伺服器沒有回傳錯誤物件；畫面一律重新讀取，不用這裡的值猜伺服器狀態。
public struct HubWriteResult: Decodable, Sendable, Equatable {
    /// 伺服器回傳的 id（新增記憶時用來打開新的那筆）。
    public var id: String?
    public var revision: Int?

    public init(id: String? = nil, revision: Int? = nil) {
        self.id = id
        self.revision = revision
    }

    public init(from decoder: any Decoder) throws {
        let root = try JSONReader.root(from: decoder, expecting: "write result")
        if let error = root.object["error"], !error.isNull {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "write returned an error object"))
        }
        if root.bool("ok") == false || root.bool("success") == false {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "write not ok"))
        }
        let nested = root.reader("memory", "task", "link", "result")
        id = nested?.string("id", "memory_id", "task_id") ?? root.string("memory_id", "task_id", "id")
        revision = nested?.int("revision", "current_revision") ?? root.int("revision", "current_revision", "new_revision")
    }
}
