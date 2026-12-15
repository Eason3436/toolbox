import Foundation

/// Agent 管理清單（overview 的 `agents`）。
public struct HubAgent: Decodable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String
    /// 後端啟用狀態，不是即時在線。
    public var enabled: Bool
    public var identityScope: IdentityScope
    /// 最後心跳；nil 顯示「尚無心跳紀錄」。
    public var lastSeen: Date?
    public var capabilities: [String]
    /// 伺服器登記的顯示名稱（有才有）。只用在 Registry 不認得的 Agent。
    public var displayName: String?

    enum CodingKeys: String, CodingKey {
        case id, enabled, capabilities, name, label
        case identityScope = "identity_scope"
        case lastSeen = "last_seen"
        case displayName = "display_name"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = container.lossyString(forKey: .id), !id.isEmpty else {
            throw DecodingError.keyNotFound(CodingKeys.id, .init(codingPath: container.codingPath, debugDescription: "Agent id missing"))
        }
        self.id = id
        enabled = container.lossyBool(forKey: .enabled) ?? false
        identityScope = IdentityScope(rawValue: container.lossyString(forKey: .identityScope))
        lastSeen = container.lossyDate(forKey: .lastSeen)
        let rawCapabilities = (try? container.decodeIfPresent([JSONValue].self, forKey: .capabilities)) ?? nil
        capabilities = (rawCapabilities ?? []).compactMap(\.stringValue)
        displayName = [CodingKeys.displayName, .name, .label].lazy
            .compactMap { container.lossyString(forKey: $0)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    public init(id: String, enabled: Bool, identityScope: IdentityScope, lastSeen: Date?, capabilities: [String], displayName: String? = nil) {
        self.displayName = displayName
        self.id = id
        self.enabled = enabled
        self.identityScope = identityScope
        self.lastSeen = lastSeen
        self.capabilities = capabilities
    }
}

/// Agent 的身分範圍。`shared_account` 必須在畫面上標明「共用帳號」。
public enum IdentityScope: Sendable, Hashable {
    case personal
    case sharedAccount
    case other(String)
    case unknown

    public init(rawValue: String?) {
        switch rawValue?.lowercased() {
        case nil, "": self = .unknown
        case "personal", "individual", "owner": self = .personal
        case "shared_account", "shared-account", "shared": self = .sharedAccount
        case let value?: self = .other(value)
        }
    }

    public var rawLabel: String {
        switch self {
        case .personal: return "personal"
        case .sharedAccount: return "shared_account"
        case .other(let value): return value
        case .unknown: return "—"
        }
    }

    public var label: String {
        switch self {
        case .personal: return "個人帳號"
        case .sharedAccount: return "共用帳號"
        case .other(let value): return value
        case .unknown: return "未標示"
        }
    }

    public var isSharedAccount: Bool {
        if case .sharedAccount = self { return true }
        return false
    }
}

/// Agent capability 的可讀說明；不認得的照原字串顯示。
public enum AgentCapability {
    public static func label(for raw: String) -> String {
        let known: [String: String] = [
            "read_memory": "讀取記憶",
            "write_memory": "寫入記憶",
            "save_memory": "保存記憶",
            "search_memory": "搜尋記憶",
            "read_tasks": "讀取任務",
            "write_tasks": "寫入任務",
            "create_task": "建立任務",
            "claim_task": "認領任務",
            "handoff_task": "交接任務",
            "update_task": "更新任務",
            "read_workspace": "讀取工作區",
            "write_workspace": "寫入工作區",
            "resume_workspace": "續作工作區",
            "save_checkpoint": "保存 checkpoint",
            "read_recap": "讀取 Recap",
            "search_recap": "搜尋 Recap",
            "heartbeat": "回報心跳",
        ]
        return known[raw.lowercased()] ?? raw
    }
}
