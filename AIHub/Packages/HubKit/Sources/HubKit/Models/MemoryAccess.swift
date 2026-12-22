import Foundation

// 記憶庫分類與各 Agent 的存取權限（ai-hub-ios 的 memory_access）。
// 記憶庫跟來源分類（scope）、分享範圍（visibility）、權限模式（profile）是不同的東西：
// 這裡的權限只會再縮小 Agent 原本能存取的範圍，不會放寬。

/// 一個 Agent 對一個記憶庫的權限。沒有設定過就是拒絕。
public enum MemoryAccessLevel: String, Sendable, Hashable, CaseIterable, Comparable {
    case deny, read, write

    private var rank: Int {
        switch self {
        case .deny: return 0
        case .read: return 1
        case .write: return 2
        }
    }

    public static func < (lhs: MemoryAccessLevel, rhs: MemoryAccessLevel) -> Bool { lhs.rank < rhs.rank }

    public var label: String {
        switch self {
        case .deny: return "拒絕"
        case .read: return "唯讀"
        case .write: return "讀寫"
        }
    }

    public var explanation: String {
        switch self {
        case .deny: return "看不到這個記憶庫，包括標題和筆數。"
        case .read: return "可以搜尋和讀取，不能新增或修改。"
        case .write: return "可以讀取、新增和修改，不能移動分類或改分享範圍。"
        }
    }

    public var systemImage: String {
        switch self {
        case .deny: return "nosign"
        case .read: return "eye"
        case .write: return "pencil"
        }
    }
}

/// 記憶庫（私人、課業、開發、自訂、未分類）。
public struct MemoryLibrary: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case `private`, schoolwork, development, unclassified, custom

        init(raw: String?) {
            switch raw?.lowercased() {
            case "private": self = .private
            case "schoolwork": self = .schoolwork
            case "development": self = .development
            case "unclassified": self = .unclassified
            default: self = .custom
            }
        }
    }

    public var id: String
    public var kind: Kind
    public var name: String
    public var revision: Int?
    public var count: Int?

    public static let maxNameLength = 40

    public init(id: String, kind: Kind, name: String, revision: Int?, count: Int? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.revision = revision
        self.count = count
    }

    init?(reader: JSONReader) {
        guard let id = reader.string("id"), let name = reader.string("name") else { return nil }
        self.init(id: id, kind: Kind(raw: reader.string("kind")), name: name, revision: reader.int("revision"), count: reader.int("count"))
    }

    public var systemImage: String {
        switch kind {
        case .private: return "lock.rectangle.stack"
        case .schoolwork: return "graduationcap"
        case .development: return "hammer"
        case .unclassified: return "tray"
        case .custom: return "books.vertical"
        }
    }

    /// 「未分類」是還沒整理的記憶的固定位置，不能改名；沒有版本號就不能安全修改。
    public var isRenamable: Bool { kind != .unclassified && revision != nil }

    public static func nameIssue(_ name: String, existing: [MemoryLibrary], excluding id: String? = nil) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "請輸入名稱。" }
        if trimmed.count > maxNameLength { return "名稱最多 \(maxNameLength) 字。" }
        if existing.contains(where: { $0.id != id && $0.name.lowercased() == trimmed.lowercased() }) { return "已經有同名的記憶庫。" }
        return nil
    }
}

/// 啟用限制前的試算：現在讀得到／寫得到幾筆，啟用後剩幾筆。
public struct MemoryAccessImpact: Sendable, Hashable {
    public var readableNow: Int
    public var readableAfter: Int
    public var writableNow: Int
    public var writableAfter: Int

    public init(readableNow: Int, readableAfter: Int, writableNow: Int, writableAfter: Int) {
        self.readableNow = readableNow
        self.readableAfter = readableAfter
        self.writableNow = writableNow
        self.writableAfter = writableAfter
    }

    init?(reader: JSONReader) {
        guard let readableNow = reader.int("readable_now"), let readableAfter = reader.int("readable_after"),
              let writableNow = reader.int("writable_now"), let writableAfter = reader.int("writable_after")
        else { return nil }
        self.init(readableNow: readableNow, readableAfter: readableAfter, writableNow: writableNow, writableAfter: writableAfter)
    }

    public var losesAccess: Bool { readableAfter < readableNow || writableAfter < writableNow }
}

/// 一個 Agent 在權限矩陣裡的一列。
public struct MemoryAccessAgent: Sendable, Hashable, Identifiable {
    public var id: String
    /// 伺服器說 App 能不能改這個 Agent。
    public var manageable: Bool
    /// 記憶庫權限以外的條件（啟用、期限、權限模式、OAuth scope、身分）最多允許到哪裡；nil＝伺服器沒說。
    public var ceiling: MemoryAccessLevel?
    /// 造成上限的原因代碼。
    public var limits: [String]
    public var grants: [String: MemoryAccessLevel]
    public var impact: MemoryAccessImpact?

    public init(id: String, manageable: Bool, ceiling: MemoryAccessLevel?, limits: [String] = [],
                grants: [String: MemoryAccessLevel] = [:], impact: MemoryAccessImpact? = nil) {
        self.id = id
        self.manageable = manageable
        self.ceiling = ceiling
        self.limits = limits
        self.grants = grants
        self.impact = impact
    }

    init?(reader: JSONReader) {
        guard let id = reader.string("agent_id") else { return nil }
        self.id = id
        manageable = reader.bool("manageable") ?? false
        ceiling = reader.string("ceiling").flatMap(MemoryAccessLevel.init(rawValue:))
        limits = (reader.array("limits") ?? []).compactMap(JSONReader.text)
        grants = (reader.reader("grants")?.object ?? [:]).compactMapValues { $0.stringValue.flatMap(MemoryAccessLevel.init(rawValue:)) }
        impact = reader.reader("impact").flatMap(MemoryAccessImpact.init(reader:))
    }

    /// 設定的權限；沒設定過就是拒絕。
    public func granted(_ libraryID: String) -> MemoryAccessLevel {
        grants[libraryID] ?? .deny
    }

    /// 實際上限：設定的權限和其他條件取較小的。
    public func effective(_ level: MemoryAccessLevel) -> MemoryAccessLevel {
        min(level, ceiling ?? level)
    }

    /// 為什麼實際權限比設定的小；沒有被限制時是 nil。
    public func limitReason(for level: MemoryAccessLevel) -> String? {
        let effective = effective(level)
        guard effective < level else { return nil }
        let reasons = limits.map(Self.limitLabel)
        let because = reasons.isEmpty ? "這個 Agent 的其他授權" : reasons.joined(separator: "、")
        return "實際為「\(effective.label)」：受\(because)限制。"
    }

    static func limitLabel(_ code: String) -> String {
        switch code {
        case "disabled": return "已暫停"
        case "expired": return "已過期"
        case "profile": return "權限模式"
        case "oauth_scope": return "連線授權範圍"
        case "identity": return "帳號身分"
        default: return code
        }
    }
}

/// 權限與分類的稽核紀錄（只有 ID 與設定值，沒有記憶內容）。
public struct MemoryAccessAuditEntry: Sendable, Hashable, Identifiable {
    public var id: String
    public var at: Date?
    public var action: String
    public var agentID: String?
    public var libraryID: String?
    public var before: String?
    public var after: String?

    public init(id: String, at: Date?, action: String, agentID: String? = nil, libraryID: String? = nil, before: String? = nil, after: String? = nil) {
        self.id = id
        self.at = at
        self.action = action
        self.agentID = agentID
        self.libraryID = libraryID
        self.before = before
        self.after = after
    }

    init?(reader: JSONReader) {
        guard let id = reader.string("id"), let action = reader.string("action") else { return nil }
        self.init(id: id, at: reader.date("at"), action: action, agentID: reader.string("agent_id"), libraryID: reader.string("library_id"),
                  before: reader.string("before_value"), after: reader.string("after_value"))
    }
}

/// `memory_access` 的回應：記憶庫、權限矩陣、是否已啟用限制。
public struct MemoryAccessState: Decodable, Sendable, Equatable {
    /// 已啟用：伺服器對每個 Agent 的請求套用這份矩陣。false：只是設定好，Agent 仍照原本的授權存取。
    public var isEnforced: Bool
    /// 整份矩陣的版本；寫入時帶回去擋衝突。
    public var revision: Int
    public var libraries: [MemoryLibrary]
    public var agents: [MemoryAccessAgent]
    public var audit: [MemoryAccessAuditEntry]
    /// 伺服器上沒有擁有者的記憶筆數；處理完之前不能啟用。
    public var unownedCount: Int

    public init(isEnforced: Bool, revision: Int, libraries: [MemoryLibrary], agents: [MemoryAccessAgent], audit: [MemoryAccessAuditEntry] = [], unownedCount: Int = 0) {
        self.unownedCount = unownedCount
        self.isEnforced = isEnforced
        self.revision = revision
        self.libraries = libraries
        self.agents = agents
        self.audit = audit
    }

    /// 權限資料不能猜：模式、版本、記憶庫或 Agent 有一筆看不懂就整份當作格式不符。
    public init(from decoder: any Decoder) throws {
        let root = try JSONReader.root(from: decoder, expecting: "memory access")
        guard let mode = root.string("mode"), ["off", "enforce"].contains(mode), let revision = root.int("acl_revision"),
              let rawLibraries = root.array("libraries"), let rawAgents = root.array("agents")
        else {
            throw DecodingError.keyNotFound(DynamicKey("mode"), .init(codingPath: decoder.codingPath, debugDescription: "memory access fields missing"))
        }
        let libraries = rawLibraries.compactMap { JSONReader($0).flatMap(MemoryLibrary.init(reader:)) }
        let agents = rawAgents.compactMap { JSONReader($0).flatMap(MemoryAccessAgent.init(reader:)) }
        guard libraries.count == rawLibraries.count, agents.count == rawAgents.count else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unreadable library or agent"))
        }
        self.init(isEnforced: mode == "enforce", revision: revision, libraries: libraries, agents: agents,
                  audit: (root.array("audit") ?? []).compactMap { JSONReader($0).flatMap(MemoryAccessAuditEntry.init(reader:)) },
                  unownedCount: root.int("unowned_count") ?? 0)
    }

    public func library(id: String?) -> MemoryLibrary? {
        libraries.first { $0.id == id }
    }

    public func agent(id: String) -> MemoryAccessAgent? {
        agents.first { $0.id == id }
    }

    /// 把記憶從這些記憶庫移到 `target` 後，每個 Agent 的有效權限怎麼變（只列有變的）。
    public func moveEffects(from sources: Set<String>, to target: String) -> [MemoryAccessChange] {
        agents.flatMap { agent in
            sources.sorted().compactMap { source -> MemoryAccessChange? in
                let before = agent.effective(agent.granted(source))
                let after = agent.effective(agent.granted(target))
                guard before != after else { return nil }
                return MemoryAccessChange(agentID: agent.id, libraryID: source, from: before, to: after)
            }
        }
    }
}

/// 一個 Agent × 記憶庫的權限變更。
public struct MemoryAccessChange: Sendable, Hashable, Identifiable {
    public var agentID: String
    public var libraryID: String
    public var from: MemoryAccessLevel
    public var to: MemoryAccessLevel

    public init(agentID: String, libraryID: String, from: MemoryAccessLevel, to: MemoryAccessLevel) {
        self.agentID = agentID
        self.libraryID = libraryID
        self.from = from
        self.to = to
    }

    public var id: String { "\(agentID)|\(libraryID)" }
    /// 放寬（給更多權限）。
    public var isWidening: Bool { to > from }
}

/// 權限畫面的草稿：以讀到的那份矩陣為基準，送出時帶它的版本；伺服器版本變了就 409，不覆蓋。
public struct MemoryAccessDraft: Sendable, Equatable {
    public struct Cell: Sendable, Hashable {
        public var agentID: String
        public var libraryID: String

        public init(agentID: String, libraryID: String) {
            self.agentID = agentID
            self.libraryID = libraryID
        }
    }

    public let base: MemoryAccessState
    private var edits: [Cell: MemoryAccessLevel] = [:]

    public init(base: MemoryAccessState) {
        self.base = base
    }

    public subscript(cell: Cell) -> MemoryAccessLevel {
        get { edits[cell] ?? original(cell) }
        set { edits[cell] = newValue == original(cell) ? nil : newValue }
    }

    private func original(_ cell: Cell) -> MemoryAccessLevel {
        base.agent(id: cell.agentID)?.granted(cell.libraryID) ?? .deny
    }

    public var changes: [MemoryAccessChange] {
        edits
            .map { MemoryAccessChange(agentID: $0.key.agentID, libraryID: $0.key.libraryID, from: original($0.key), to: $0.value) }
            .sorted { $0.id < $1.id }
    }

    public var hasChanges: Bool { !edits.isEmpty }

    public func makeUpdate() -> MemoryAccessUpdate? {
        hasChanges ? MemoryAccessUpdate(expectedRevision: base.revision, changes: changes) : nil
    }
}
