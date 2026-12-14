import Foundation

extension KeyedDecodingContainer {
    /// 整數欄位：接受數字或數字字串；缺少、null 或型別不符時回傳 nil（不讓單一欄位拖垮整份回應）。
    func lossyInt(forKey key: Key) -> Int? {
        guard let value = try? decodeIfPresent(JSONValue.self, forKey: key) else { return nil }
        return value.intValue
    }

    /// 字串欄位：缺少、null 或型別不符時回傳 nil。
    func lossyString(forKey key: Key) -> String? {
        guard let value = try? decodeIfPresent(JSONValue.self, forKey: key) else { return nil }
        switch value {
        case .string(let string): return string
        case .number: return value.displayText
        default: return nil
        }
    }

    /// 時間欄位：格式不對時回傳 nil。
    func lossyDate(forKey key: Key) -> Date? {
        guard let raw = lossyString(forKey: key) else { return nil }
        return HubDate.parse(raw)
    }

    func lossyBool(forKey key: Key) -> Bool? {
        guard let value = try? decodeIfPresent(JSONValue.self, forKey: key) else { return nil }
        switch value {
        case .bool(let bool): return bool
        case .string(let string):
            switch string.lowercased() {
            case "true", "t", "1": return true
            case "false", "f", "0": return false
            default: return nil
            }
        case .number(let number): return number != 0
        default: return nil
        }
    }

    /// 陣列欄位：缺少或 null 時是空陣列；個別元素解不開就略過，並回報略過幾筆。
    func lossyArray<Element: Decodable>(of type: Element.Type, forKey key: Key) throws -> (values: [Element], skipped: Int) {
        guard contains(key), try !decodeNil(forKey: key) else { return ([], 0) }
        let raw = try decode([JSONValue].self, forKey: key)
        var values: [Element] = []
        var skipped = 0
        let decoder = HubDate.makeDecoder()
        let encoder = JSONEncoder()
        for item in raw {
            if let data = try? encoder.encode(item), let value = try? decoder.decode(Element.self, from: data) {
                values.append(value)
            } else {
                skipped += 1
            }
        }
        return (values, skipped)
    }
}
