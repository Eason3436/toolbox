import Foundation

/// 個人延續偏好（`ai_hub.continuity_preferences`）。
/// 整份存成 JSON 物件，已知欄位提供可讀翻譯，未來新增的欄位照原樣列出。
public struct ContinuityPreferences: Decodable, Sendable, Equatable, Hashable {
    public var values: [String: JSONValue]

    public init(values: [String: JSONValue]) {
        self.values = values
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        values = try container.decode([String: JSONValue].self)
    }

    /// 已知欄位的順序與說明。
    public static let knownKeys: [String] = [
        "response_language",
        "response_style",
        "continuity_goal",
        "preserve_user_requirements",
        "reuse_accessible_context",
        "ask_when_ambiguous",
        "never_save_credentials",
    ]

    /// 不顯示成偏好列的中繼欄位。
    static let metadataKeys: Set<String> = ["revision", "updated_at", "updated_by", "user_id", "owner_id", "id", "created_at"]

    public struct Item: Sendable, Hashable, Identifiable {
        public var key: String
        public var title: String
        public var value: String
        public var detail: String?
        public var isKnown: Bool
        public var id: String { key }
    }

    /// 給設定頁的列表：已知欄位照固定順序，其餘欄位排在後面。
    public var items: [Item] {
        var result: [Item] = []
        for key in Self.knownKeys {
            guard let value = values[key] else { continue }
            result.append(Self.describe(key: key, value: value))
        }
        let extra = values.keys
            .filter { !Self.knownKeys.contains($0) && !Self.metadataKeys.contains($0) }
            .sorted()
        for key in extra {
            result.append(Item(key: key, title: key, value: values[key]!.displayText, detail: "這個欄位 App 還不認得，照原值顯示。", isKnown: false))
        }
        return result
    }

    public var revision: Int? { values["revision"]?.intValue }

    public var updatedAt: Date? { values["updated_at"]?.stringValue.flatMap(HubDate.parse) }

    static func describe(key: String, value: JSONValue) -> Item {
        switch key {
        case "response_language":
            return Item(key: key, title: "回覆語言", value: languageLabel(value), detail: nil, isKnown: true)
        case "response_style":
            return Item(key: key, title: "回覆風格", value: styleLabel(value), detail: nil, isKnown: true)
        case "continuity_goal":
            return Item(key: key, title: "延續目標", value: value.displayText, detail: nil, isKnown: true)
        case "preserve_user_requirements":
            return Item(key: key, title: "保留使用者原始要求", value: toggleLabel(value), detail: "切換 AI 時沿用原本的要求，不重新詮釋。", isKnown: true)
        case "reuse_accessible_context":
            return Item(key: key, title: "沿用可存取的工作情境", value: toggleLabel(value), detail: "只限已授權的工作區、記憶與任務。", isKnown: true)
        case "ask_when_ambiguous":
            return Item(key: key, title: "不明確時先詢問", value: toggleLabel(value), detail: nil, isKnown: true)
        case "never_save_credentials":
            return Item(key: key, title: "絕不保存憑證", value: toggleLabel(value), detail: "密碼、Token、金鑰不寫進記憶或工作區。", isKnown: true)
        default:
            return Item(key: key, title: key, value: value.displayText, detail: nil, isKnown: false)
        }
    }

    static func toggleLabel(_ value: JSONValue) -> String {
        switch value {
        case .bool(let flag): return flag ? "開啟" : "關閉"
        default: return value.displayText
        }
    }

    static func languageLabel(_ value: JSONValue) -> String {
        guard let raw = value.stringValue else { return value.displayText }
        let known: [String: String] = [
            "zh-hant-tw": "台灣繁體中文",
            "zh-tw": "台灣繁體中文",
            "zh-hant": "繁體中文",
            "zh-hans": "簡體中文",
            "zh-cn": "簡體中文",
            "en": "英文",
            "en-us": "英文（美國）",
            "ja": "日文",
        ]
        if let label = known[raw.lowercased()] { return "\(label)（\(raw)）" }
        return raw
    }

    static func styleLabel(_ value: JSONValue) -> String {
        guard let raw = value.stringValue else { return value.displayText }
        let known: [String: String] = [
            "concise": "簡潔",
            "brief": "簡短",
            "detailed": "詳細",
            "balanced": "平衡",
            "casual": "口語",
            "formal": "正式",
        ]
        return known[raw.lowercased()] ?? raw
    }
}
