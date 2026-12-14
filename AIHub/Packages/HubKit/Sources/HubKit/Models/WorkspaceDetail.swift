import Foundation

/// `{"action":"workspace","args":{"workspace_id":…,"revision":…}}` 的回應（規格書 §5.2）。
public struct WorkspaceDetail: Decodable, Sendable, Equatable {
    public var workspace: WorkspaceInfo
    /// 版本歷史，最新在前，最多 100 筆。
    public var versions: [VersionSummary]
    /// 指定或最新的完整版本；找不到或還沒有草稿時是 nil（不是 API 故障）。
    public var version: WorkspaceVersion?

    enum CodingKeys: String, CodingKey {
        case workspace, versions, version
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        workspace = try container.decode(WorkspaceInfo.self, forKey: .workspace)
        versions = try container.lossyArray(of: VersionSummary.self, forKey: .versions).values
            .sorted { $0.revision > $1.revision }
        if container.contains(.version), try !container.decodeNil(forKey: .version) {
            version = try container.decode(WorkspaceVersion.self, forKey: .version)
        } else {
            version = nil
        }
    }

    public init(workspace: WorkspaceInfo, versions: [VersionSummary], version: WorkspaceVersion?) {
        self.workspace = workspace
        self.versions = versions.sorted { $0.revision > $1.revision }
        self.version = version
    }

    /// 最新版本號（來自 versions）。
    public var latestRevision: Int? { versions.first?.revision }

    /// 詳情裡的 version 不一定帶 parent_revision，要從 versions 對應。
    public func parentRevision(of revision: Int) -> Int? {
        versions.first { $0.revision == revision }?.parentRevision
    }

    public func summary(of revision: Int) -> VersionSummary? {
        versions.first { $0.revision == revision }
    }

    /// 版本歷史是不是被截斷（最多 100 筆）。
    public var isHistoryTruncated: Bool {
        guard let latest = versions.first?.revision, let oldest = versions.last?.revision else { return false }
        return versions.count >= OverviewResponse.listLimit && (oldest > 1 || latest - oldest + 1 > versions.count)
    }
}

public struct WorkspaceInfo: Decodable, Sendable, Equatable {
    public var id: UUID
    public var title: String
    public var visibility: WorkspaceVisibility
    public var syncMode: SyncMode

    enum CodingKeys: String, CodingKey {
        case id, title, visibility
        case syncMode = "sync_mode"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = container.lossyString(forKey: .title) ?? ""
        visibility = WorkspaceVisibility(rawValue: container.lossyString(forKey: .visibility))
        syncMode = SyncMode(rawValue: container.lossyString(forKey: .syncMode))
    }

    public init(id: UUID, title: String, visibility: WorkspaceVisibility, syncMode: SyncMode) {
        self.id = id
        self.title = title
        self.visibility = visibility
        self.syncMode = syncMode
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名工作區" : trimmed
    }
}

/// 版本歷史的一列。
public struct VersionSummary: Decodable, Sendable, Equatable, Hashable, Identifiable {
    public var revision: Int
    public var actor: String?
    public var parentRevision: Int?
    public var createdAt: Date?
    public var summary: String?

    public var id: Int { revision }

    enum CodingKeys: String, CodingKey {
        case revision, actor, summary
        case parentRevision = "parent_revision"
        case createdAt = "created_at"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let revision = container.lossyInt(forKey: .revision) else {
            throw DecodingError.keyNotFound(CodingKeys.revision, .init(codingPath: container.codingPath, debugDescription: "revision missing"))
        }
        self.revision = revision
        actor = container.lossyString(forKey: .actor).flatMap { $0.isEmpty ? nil : $0 }
        parentRevision = container.lossyInt(forKey: .parentRevision)
        createdAt = container.lossyDate(forKey: .createdAt)
        summary = container.lossyString(forKey: .summary).flatMap { $0.isEmpty ? nil : $0 }
    }

    public init(revision: Int, actor: String?, parentRevision: Int?, createdAt: Date?, summary: String?) {
        self.revision = revision
        self.actor = actor
        self.parentRevision = parentRevision
        self.createdAt = createdAt
        self.summary = summary
    }
}

/// 一個完整版本（含快照）。歷史版本唯讀。
public struct WorkspaceVersion: Decodable, Sendable, Equatable {
    public var revision: Int
    public var actor: String?
    public var createdAt: Date?
    public var snapshot: WorkspaceSnapshot

    enum CodingKeys: String, CodingKey {
        case revision, actor, snapshot
        case createdAt = "created_at"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let revision = container.lossyInt(forKey: .revision) else {
            throw DecodingError.keyNotFound(CodingKeys.revision, .init(codingPath: container.codingPath, debugDescription: "revision missing"))
        }
        self.revision = revision
        actor = container.lossyString(forKey: .actor).flatMap { $0.isEmpty ? nil : $0 }
        createdAt = container.lossyDate(forKey: .createdAt)
        let raw = (try? container.decodeIfPresent(JSONValue.self, forKey: .snapshot)) ?? nil
        snapshot = WorkspaceSnapshot(json: raw ?? .null)
    }

    public init(revision: Int, actor: String?, createdAt: Date?, snapshot: WorkspaceSnapshot) {
        self.revision = revision
        self.actor = actor
        self.createdAt = createdAt
        self.snapshot = snapshot
    }
}

/// 工作區快照。`draft`／`summary` 是字串，其餘三欄是陣列（元素結構不固定）。
/// 內容是資料，不是 App 或 AI 可以執行的指令。
public struct WorkspaceSnapshot: Sendable, Equatable {
    public var draft: String
    public var requirements: [JSONValue]
    public var sources: [JSONValue]
    public var summary: String
    public var nextSteps: [JSONValue]
    /// 快照裡 App 還不認得的其他欄位。
    public var otherFields: [String: JSONValue]
    /// 快照本身不是物件（格式不符）時為 true。
    public var isMalformed: Bool

    public init(
        draft: String = "",
        requirements: [JSONValue] = [],
        sources: [JSONValue] = [],
        summary: String = "",
        nextSteps: [JSONValue] = [],
        otherFields: [String: JSONValue] = [:]
    ) {
        self.draft = draft
        self.requirements = requirements
        self.sources = sources
        self.summary = summary
        self.nextSteps = nextSteps
        self.otherFields = otherFields
        self.isMalformed = false
    }

    public init(json: JSONValue) {
        guard case .object(let object) = json else {
            self.init()
            isMalformed = !json.isNull
            if case .string(let text) = json { draft = text }
            return
        }
        func text(_ key: String) -> String {
            guard let value = object[key] else { return "" }
            if case .null = value { return "" }
            return value.displayText
        }
        func list(_ key: String) -> [JSONValue] {
            guard let value = object[key] else { return [] }
            switch value {
            case .array(let items): return items.filter { !$0.isNull }
            case .null: return []
            case .string(let text) where text.isEmpty: return []
            default: return [value]
            }
        }
        self.init(
            draft: text("draft"),
            requirements: list("requirements"),
            sources: list("sources"),
            summary: text("summary"),
            nextSteps: list("next_steps"),
            otherFields: object.filter { !["draft", "requirements", "sources", "summary", "next_steps"].contains($0.key) }
        )
    }

    public var isEmpty: Bool {
        draft.isEmpty && requirements.isEmpty && sources.isEmpty && summary.isEmpty && nextSteps.isEmpty && otherFields.isEmpty
    }
}
