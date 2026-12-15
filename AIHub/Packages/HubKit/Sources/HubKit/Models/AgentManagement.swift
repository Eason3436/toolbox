import Foundation

// `{"action":"agents","args":{}}` 的回應（ai-hub-ios V2）：agents、profiles、audit、max_renew_days。
// profiles 和 audit 的欄位文件沒寫死，這裡寬鬆解碼：認得的欄位整理好，其他欄位原樣保留給畫面列出，
// 不猜、不補值。

// MARK: - 權限模式

/// 權限模式（profile）。可選的項目以伺服器回傳的 `profiles` 為準。
public struct AgentProfile: Sendable, Hashable, Identifiable {
    public var id: String
    /// 伺服器給的名稱。
    public var serverLabel: String?
    /// 伺服器給的說明。
    public var detail: String?
    /// 這個模式包含的 capability（伺服器有列才有）。
    public var capabilities: [String]

    public init(id: String, serverLabel: String? = nil, detail: String? = nil, capabilities: [String] = []) {
        self.id = id
        self.serverLabel = serverLabel
        self.detail = detail
        self.capabilities = capabilities
    }

    /// V2 文件列出的四種模式（權限由小到大）。伺服器沒回傳 profiles 時才用這份當選項。
    public static let documentedIDs = ["connection", "read_only", "workspace", "collaboration"]

    public static var documented: [AgentProfile] {
        documentedIDs.map { AgentProfile(id: $0) }
    }

    /// 畫面上的名稱：認得的用中文，其次是伺服器的名稱，最後是原始 id。
    public var label: String {
        Self.knownLabel(id) ?? serverLabel ?? id
    }

    public var isDocumented: Bool { Self.knownLabel(id) != nil }

    public static func label(for id: String?) -> String {
        guard let id, !id.isEmpty else { return "未設定" }
        return knownLabel(id) ?? id
    }

    static func knownLabel(_ id: String) -> String? {
        switch id.lowercased() {
        case "connection": return "僅連線"
        case "read_only", "readonly", "read-only": return "唯讀"
        case "workspace": return "工作區"
        case "collaboration": return "協作"
        default: return nil
        }
    }

    /// 權限由小到大的順序；文件以外的排在後面（保持伺服器的順序）。
    var documentedRank: Int {
        Self.documentedIDs.firstIndex(of: id.lowercased()) ?? Self.documentedIDs.count
    }

    /// 解析 `profiles`：可以是字串陣列、物件陣列，或以模式 id 為 key 的物件。
    static func list(from value: JSONValue?) -> [AgentProfile] {
        var result: [AgentProfile] = []
        func append(_ profile: AgentProfile?) {
            guard let profile, !profile.id.isEmpty, !result.contains(where: { $0.id == profile.id }) else { return }
            result.append(profile)
        }
        switch value {
        case .array(let items):
            for item in items {
                switch item {
                case .string(let id): append(AgentProfile(id: id))
                case .object(let object): append(profile(from: object, key: nil))
                default: continue
                }
            }
        case .object(let map):
            // 以 key 為 id 的物件沒有順序：文件的四種照權限大小，其他照字母。
            let keys = map.keys.sorted { lhs, rhs in
                let left = AgentProfile(id: lhs).documentedRank
                let right = AgentProfile(id: rhs).documentedRank
                return left != right ? left < right : lhs < rhs
            }
            for key in keys {
                switch map[key] {
                case .object(let object)?: append(profile(from: object, key: key))
                case .array(let capabilities)?: append(AgentProfile(id: key, capabilities: capabilities.compactMap(\.stringValue)))
                case .string(let detail)?: append(AgentProfile(id: key, detail: detail))
                default: append(AgentProfile(id: key))
                }
            }
        default:
            break
        }
        return result
    }

    private static func profile(from object: [String: JSONValue], key: String?) -> AgentProfile? {
        let idKeys = ["id", "profile", "key", "slug", "name"]
        guard let id = key ?? idKeys.lazy.compactMap({ object[$0]?.stringValue }).first(where: { !$0.isEmpty }) else { return nil }
        var labelKeys = ["label", "title", "display_name"]
        // 有 id 時 name 才當名稱用（沒有 id 時 name 就是 id）。
        if object["id"] != nil || key != nil { labelKeys.append("name") }
        let label = labelKeys.lazy.compactMap { object[$0]?.stringValue }.first { !$0.isEmpty && $0 != id }
        let detail = ["description", "summary", "detail", "note"].lazy.compactMap { object[$0]?.stringValue }.first { !$0.isEmpty }
        let capabilities = (object["capabilities"] ?? object["tools"] ?? object["scopes"])?.arrayValue?.compactMap(\.stringValue) ?? []
        return AgentProfile(id: id, serverLabel: label, detail: detail, capabilities: capabilities)
    }
}

// MARK: - Agent

/// `agents` 回傳的一個 Agent（管理用，比 overview 的 `HubAgent` 多了憑證、期限與設定版本）。
public struct ManagedAgent: Decodable, Sendable, Hashable, Identifiable {
    public var id: String
    /// 後端啟用狀態（不是即時在線）。缺少時是 nil，App 不提供編輯，避免誤送成暫停。
    public var enabled: Bool?
    public var identityScope: IdentityScope
    public var capabilities: [String]
    public var lastSeen: Date?
    public var credentialType: String?
    public var bindingEnabled: Bool?
    public var expiresAt: Date?
    /// 目前有效的連線（session）數。
    public var validSessions: Int?
    /// 伺服器說可以在 App 裡管理才顯示編輯。缺少時當成不能管理。
    public var manageable: Bool
    public var profile: String?
    /// 設定版本：原樣保存，寫入時原樣送回 `expected_config_version`（數字、字串都不轉換）。
    public var configVersion: JSONValue?
    /// 伺服器登記的顯示名稱（有才有）。
    public var displayName: String?

    enum CodingKeys: String, CodingKey {
        case id, enabled, capabilities, manageable, profile, name, label
        case displayName = "display_name"
        case identityScope = "identity_scope"
        case lastSeen = "last_seen"
        case credentialType = "credential_type"
        case bindingEnabled = "binding_enabled"
        case expiresAt = "expires_at"
        case validSessions = "valid_sessions"
        case configVersion = "config_version"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = container.lossyString(forKey: .id), !id.isEmpty else {
            throw DecodingError.keyNotFound(CodingKeys.id, .init(codingPath: container.codingPath, debugDescription: "Agent id missing"))
        }
        self.id = id
        enabled = container.lossyBool(forKey: .enabled)
        identityScope = IdentityScope(rawValue: container.lossyString(forKey: .identityScope))
        let rawCapabilities = (try? container.decodeIfPresent([JSONValue].self, forKey: .capabilities)) ?? nil
        capabilities = (rawCapabilities ?? []).compactMap(\.stringValue)
        lastSeen = container.lossyDate(forKey: .lastSeen)
        credentialType = container.lossyString(forKey: .credentialType).flatMap { $0.isEmpty ? nil : $0 }
        bindingEnabled = container.lossyBool(forKey: .bindingEnabled)
        expiresAt = container.lossyDate(forKey: .expiresAt)
        if let count = container.lossyInt(forKey: .validSessions) {
            validSessions = count
        } else if let list = (try? container.decodeIfPresent([JSONValue].self, forKey: .validSessions)) ?? nil {
            validSessions = list.count
        } else {
            validSessions = nil
        }
        manageable = container.lossyBool(forKey: .manageable) ?? false
        profile = container.lossyString(forKey: .profile).flatMap { $0.isEmpty ? nil : $0 }
        let version = (try? container.decodeIfPresent(JSONValue.self, forKey: .configVersion)) ?? nil
        configVersion = version?.isNull == true ? nil : version
        displayName = [CodingKeys.displayName, .name, .label].lazy
            .compactMap { container.lossyString(forKey: $0)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    public init(
        id: String,
        enabled: Bool?,
        identityScope: IdentityScope,
        capabilities: [String],
        lastSeen: Date?,
        credentialType: String?,
        bindingEnabled: Bool?,
        expiresAt: Date?,
        validSessions: Int?,
        manageable: Bool,
        profile: String?,
        configVersion: JSONValue?,
        displayName: String? = nil
    ) {
        self.displayName = displayName
        self.id = id
        self.enabled = enabled
        self.identityScope = identityScope
        self.capabilities = capabilities
        self.lastSeen = lastSeen
        self.credentialType = credentialType
        self.bindingEnabled = bindingEnabled
        self.expiresAt = expiresAt
        self.validSessions = validSessions
        self.manageable = manageable
        self.profile = profile
        self.configVersion = configVersion
    }

    /// 能不能在 App 裡編輯：只看伺服器的 `manageable`，不寫死哪些 Agent 可以管。
    public var editability: AgentEditability {
        guard manageable else { return .notManageable }
        var missing: [String] = []
        if enabled == nil { missing.append("enabled") }
        if configVersion == nil { missing.append("config_version") }
        return missing.isEmpty ? .editable : .missingFields(missing)
    }

    public func isExpired(at date: Date = .now) -> Bool {
        expiresAt.map { $0 <= date } ?? false
    }
}

public enum AgentEditability: Sendable, Equatable {
    case editable
    /// 伺服器標示這個 Agent 不能在 App 裡管理。
    case notManageable
    /// 缺少寫入需要的欄位（例如 config_version），送出可能覆蓋別人的修改，所以不提供編輯。
    case missingFields([String])

    public var isEditable: Bool { self == .editable }
}

/// 憑證類型的可讀名稱；不認得的照原字串顯示。
public enum AgentCredential {
    public static func label(for raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "—" }
        switch raw.lowercased() {
        case "oauth", "oauth2", "oauth_token": return "OAuth"
        case "bearer", "bearer_token", "token", "api_token", "static_token": return "Bearer token"
        case "api_key", "apikey": return "API key"
        case "jwt": return "JWT"
        case "none": return "沒有憑證"
        default: return raw
        }
    }
}

// MARK: - 異動紀錄

/// 一筆異動紀錄。認得的欄位整理成 agent／動作／操作者／時間／變更；其他欄位放在 `extra`。
public struct AgentAuditEntry: Decodable, Sendable, Equatable, Identifiable {
    public var id: String
    public var agentID: String?
    public var action: String?
    public var actor: String?
    public var at: Date?
    public var changes: [Change]
    public var note: String?
    /// 其他欄位（已排除看起來像金鑰或 token 的欄位）。
    public var extra: [Field]

    public struct Change: Sendable, Equatable, Hashable {
        public var field: String
        public var before: JSONValue?
        public var after: JSONValue?

        public init(field: String, before: JSONValue?, after: JSONValue?) {
            self.field = field
            self.before = before
            self.after = after
        }
    }

    public struct Field: Sendable, Equatable, Hashable {
        public var key: String
        public var value: JSONValue
    }

    /// 伺服器沒給 id 時，由 `AgentsResponse` 依位置補上。
    var hasServerID: Bool

    static let idKeys = ["id", "audit_id", "event_id"]
    static let agentKeys = ["agent_id", "agent", "target_agent", "target", "subject"]
    static let actionKeys = ["action", "event", "operation", "type", "kind"]
    static let actorKeys = ["actor", "actor_email", "actor_id", "changed_by", "performed_by", "user_email", "user_id", "by"]
    static let timeKeys = ["created_at", "at", "changed_at", "occurred_at", "timestamp", "time"]
    static let noteKeys = ["note", "reason", "message", "summary", "detail", "description"]
    static let changeContainerKeys = ["changes", "diff", "changed"]
    static let beforeAfterPairs = [("before", "after"), ("old", "new"), ("previous", "next"), ("from", "to"), ("old_values", "new_values")]
    /// 扁平紀錄裡直接寫新值的欄位（例如 `{"action":"agent_update","profile":"read_only"}`）。
    static let flatChangeKeys = ["enabled", "profile", "renew_days", "expires_at", "binding_enabled", "credential_type", "config_version"]

    public init(from decoder: any Decoder) throws {
        let object = try decoder.singleValueContainer().decode([String: JSONValue].self)
        var used = Set<String>()
        func first(_ keys: [String]) -> JSONValue? {
            for key in keys {
                if let value = object[key], !value.isNull {
                    used.insert(key)
                    return value
                }
            }
            return nil
        }
        func text(_ value: JSONValue?) -> String? {
            guard let value else { return nil }
            let raw: String
            switch value {
            case .string(let string): raw = string
            case .number: raw = value.displayText
            case .object(let nested):
                raw = ["email", "name", "id"].lazy.compactMap { nested[$0]?.stringValue }.first ?? value.displayText
            default: return nil
            }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        let rawID = text(first(Self.idKeys))
        id = rawID ?? ""
        hasServerID = rawID != nil
        agentID = text(first(Self.agentKeys))
        action = text(first(Self.actionKeys))
        actor = text(first(Self.actorKeys)).map(Redaction.redactedText)
        at = first(Self.timeKeys).flatMap { $0.stringValue }.flatMap(HubDate.parse)
        note = text(first(Self.noteKeys)).map(Redaction.redactedText)

        var changes: [Change] = []
        if let container = first(Self.changeContainerKeys) {
            changes = Self.changes(from: container)
        }
        if changes.isEmpty {
            for (beforeKey, afterKey) in Self.beforeAfterPairs {
                let before = object[beforeKey]?.objectValue
                let after = object[afterKey]?.objectValue
                guard before != nil || after != nil else { continue }
                used.insert(beforeKey)
                used.insert(afterKey)
                let keys = Set((before ?? [:]).keys).union((after ?? [:]).keys).sorted(by: Self.fieldOrder)
                for key in keys where before?[key] != after?[key] {
                    changes.append(Change(field: key, before: before?[key], after: after?[key]))
                }
                break
            }
        }
        if changes.isEmpty {
            for key in Self.flatChangeKeys {
                if let value = object[key] {
                    used.insert(key)
                    changes.append(Change(field: key, before: nil, after: value))
                }
            }
        }
        self.changes = changes.filter { !Redaction.isSensitiveKey($0.field) }.map {
            Change(field: $0.field, before: $0.before.map(Redaction.redacted), after: $0.after.map(Redaction.redacted))
        }

        extra = object.keys.sorted()
            .filter { !used.contains($0) && !Redaction.isSensitiveKey($0) }
            .compactMap { key in
                guard let value = object[key], !value.isNull else { return nil }
                return Field(key: key, value: Redaction.redacted(value))
            }
    }

    public init(id: String, agentID: String?, action: String?, actor: String?, at: Date?, changes: [Change], note: String? = nil, extra: [Field] = []) {
        self.id = id
        self.agentID = agentID
        self.action = action
        self.actor = actor
        self.at = at
        self.changes = changes
        self.note = note
        self.extra = extra
        hasServerID = true
    }

    static func fieldOrder(_ lhs: String, _ rhs: String) -> Bool {
        let order = flatChangeKeys
        let left = order.firstIndex(of: lhs) ?? order.count
        let right = order.firstIndex(of: rhs) ?? order.count
        return left != right ? left < right : lhs < rhs
    }

    /// `changes` 可以是 `{欄位: {from,to}}`、`{欄位: [舊, 新]}`、`{欄位: 新值}`，或 `[{field, from, to}]`。
    static func changes(from value: JSONValue) -> [Change] {
        switch value {
        case .object(let map):
            return map.keys.sorted(by: fieldOrder).compactMap { key in
                guard let entry = map[key] else { return nil }
                return change(field: key, value: entry)
            }
        case .array(let items):
            return items.compactMap { item in
                guard let object = item.objectValue,
                      let field = ["field", "key", "name", "path"].lazy.compactMap({ object[$0]?.stringValue }).first
                else { return nil }
                let (before, after) = pair(in: object)
                return Change(field: field, before: before, after: after ?? object["value"])
            }
        default:
            return []
        }
    }

    private static func change(field: String, value: JSONValue) -> Change {
        if let object = value.objectValue {
            let (before, after) = pair(in: object)
            if before != nil || after != nil {
                return Change(field: field, before: before, after: after)
            }
        }
        if let array = value.arrayValue, array.count == 2 {
            return Change(field: field, before: array[0], after: array[1])
        }
        return Change(field: field, before: nil, after: value)
    }

    private static func pair(in object: [String: JSONValue]) -> (JSONValue?, JSONValue?) {
        for (beforeKey, afterKey) in [("from", "to"), ("old", "new"), ("before", "after"), ("previous", "next")] {
            if object[beforeKey] != nil || object[afterKey] != nil {
                return (object[beforeKey], object[afterKey])
            }
        }
        return (nil, nil)
    }
}

// MARK: - 回應

public struct AgentsResponse: Decodable, Sendable, Equatable {
    public var agents: [ManagedAgent]
    /// 伺服器回傳的權限模式（可能是空的；畫面改用 `profileOptions`）。
    public var profiles: [AgentProfile]
    /// 新的在前。
    public var audit: [AgentAuditEntry]
    /// 伺服器的上限（沒給是 nil）。實際可選範圍看 `renewDaysRange`。
    public var serverMaxRenewDays: Int?
    public var capturedAt: Date?
    public var skippedItemCount: Int

    enum CodingKeys: String, CodingKey {
        case agents, profiles, audit
        case maxRenewDays = "max_renew_days"
        case capturedAt = "captured_at"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // 至少要有一個認得的欄位：{"error":…} 這種 200 回應不能被當成「沒有 Agent」。
        let identifying: [CodingKeys] = [.agents, .profiles, .audit, .maxRenewDays]
        guard identifying.contains(where: { container.contains($0) }) else {
            throw DecodingError.keyNotFound(CodingKeys.agents, .init(codingPath: [], debugDescription: "not an agents response"))
        }
        let agents = try container.lossyArray(of: ManagedAgent.self, forKey: .agents)
        let audit = try container.lossyArray(of: AgentAuditEntry.self, forKey: .audit)
        self.agents = agents.values
        profiles = AgentProfile.list(from: (try? container.decodeIfPresent(JSONValue.self, forKey: .profiles)) ?? nil)
        self.audit = Self.sortedAudit(audit.values)
        serverMaxRenewDays = container.lossyInt(forKey: .maxRenewDays)
        capturedAt = container.lossyDate(forKey: .capturedAt)
        skippedItemCount = agents.skipped + audit.skipped
    }

    public init(
        agents: [ManagedAgent],
        profiles: [AgentProfile],
        audit: [AgentAuditEntry],
        serverMaxRenewDays: Int?,
        capturedAt: Date? = nil,
        skippedItemCount: Int = 0
    ) {
        self.agents = agents
        self.profiles = profiles
        self.audit = Self.sortedAudit(audit)
        self.serverMaxRenewDays = serverMaxRenewDays
        self.capturedAt = capturedAt
        self.skippedItemCount = skippedItemCount
    }

    /// 新的在前；沒時間的放最後；沒有 id（或 id 重複）的依位置補一個穩定的 id。
    static func sortedAudit(_ entries: [AgentAuditEntry]) -> [AgentAuditEntry] {
        var seen = Set<String>()
        let numbered = entries.enumerated().map { index, entry -> AgentAuditEntry in
            var entry = entry
            if entry.id.isEmpty || seen.contains(entry.id) {
                entry.id = "audit-\(index)"
            }
            seen.insert(entry.id)
            return entry
        }
        return numbered.enumerated().sorted { lhs, rhs in
            switch (lhs.element.at, rhs.element.at) {
            case let (left?, right?) where left != right: return left > right
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    /// 期限可以調整的天數：1 天到 min(伺服器上限, 90)。
    public var renewDaysRange: ClosedRange<Int> {
        let upper = min(max(serverMaxRenewDays ?? AgentUpdate.renewDaysLimit.upperBound, 1), AgentUpdate.renewDaysLimit.upperBound)
        return 1...upper
    }

    /// 權限模式的選項：伺服器有回傳就用伺服器的；沒有才用文件列的四種。
    /// 目前設定的模式不在清單裡時也放進去，畫面才不會顯示成「沒選」。
    public func profileOptions(including current: String? = nil) -> [AgentProfile] {
        var options = profiles.isEmpty ? AgentProfile.documented : profiles
        if let current, !current.isEmpty, !options.contains(where: { $0.id == current }) {
            options.append(AgentProfile(id: current))
        }
        return options
    }

    /// 是不是用文件的四種代替（伺服器沒回傳 profiles）。
    public var usesDocumentedProfiles: Bool { profiles.isEmpty }

    public func agent(id: String) -> ManagedAgent? {
        agents.first { $0.id == id }
    }

    public func audit(for agentID: String) -> [AgentAuditEntry] {
        audit.filter { $0.agentID?.caseInsensitiveCompare(agentID) == .orderedSame }
    }

    public func profile(id: String?) -> AgentProfile? {
        guard let id else { return nil }
        return profiles.first { $0.id == id }
    }

    public var manageableCount: Int { agents.filter(\.manageable).count }
}

// MARK: - 敏感內容

/// 紀錄裡如果混進 token、金鑰之類的值，畫面上一律遮住。
public enum Redaction {
    static let sensitiveFragments = ["token", "secret", "password", "passwd", "authorization", "api_key", "apikey", "jwt", "cookie", "private_key", "service_role"]

    public static func isSensitiveKey(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return sensitiveFragments.contains { lowered.contains($0) }
    }

    public static func looksSensitive(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return text.contains("eyJ") || lowered.contains("bearer ") || lowered.hasPrefix("sb_secret_") || lowered.contains("service_role")
    }

    public static let hidden = "（已隱藏）"

    static func redactedText(_ text: String) -> String {
        looksSensitive(text) ? hidden : text
    }

    static func redacted(_ value: JSONValue) -> JSONValue {
        switch value {
        case .string(let text):
            return .string(redactedText(text))
        case .array(let items):
            return .array(items.map(redacted))
        case .object(let object):
            var result: [String: JSONValue] = [:]
            for (key, nested) in object {
                result[key] = isSensitiveKey(key) ? .string(hidden) : redacted(nested)
            }
            return .object(result)
        default:
            return value
        }
    }

    /// 遮住 email 的大部分（跟設定頁的帳號一樣）。
    public static func maskedEmail(_ email: String) -> String {
        guard let at = email.firstIndex(of: "@") else { return email }
        let name = email[..<at]
        let domain = email[email.index(after: at)...]
        let visible = name.prefix(2)
        return "\(visible)\(String(repeating: "•", count: max(1, min(6, name.count - visible.count))))@\(domain)"
    }
}
