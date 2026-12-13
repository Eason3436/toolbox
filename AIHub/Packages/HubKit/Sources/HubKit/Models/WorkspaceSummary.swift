import Foundation

/// overview 裡的工作區摘要。
public struct WorkspaceSummary: Decodable, Sendable, Equatable, Identifiable, Hashable {
    public var id: UUID
    public var title: String
    public var visibility: WorkspaceVisibility
    /// 最新版本號；還沒有任何版本時是 0。
    public var revision: Int
    public var lastEditor: String?
    public var lastActivity: Date?
    public var syncMode: SyncMode
    /// 待辦步驟數（可能是 null）。
    public var pendingSteps: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, visibility, revision
        case lastEditor = "last_editor"
        case lastActivity = "last_activity"
        case syncMode = "sync_mode"
        case pendingSteps = "pending_steps"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = container.lossyString(forKey: .title) ?? ""
        visibility = WorkspaceVisibility(rawValue: container.lossyString(forKey: .visibility))
        revision = container.lossyInt(forKey: .revision) ?? 0
        lastEditor = container.lossyString(forKey: .lastEditor).flatMap { $0.isEmpty ? nil : $0 }
        lastActivity = container.lossyDate(forKey: .lastActivity)
        syncMode = SyncMode(rawValue: container.lossyString(forKey: .syncMode))
        pendingSteps = container.lossyInt(forKey: .pendingSteps)
    }

    public init(
        id: UUID,
        title: String,
        visibility: WorkspaceVisibility,
        revision: Int,
        lastEditor: String?,
        lastActivity: Date?,
        syncMode: SyncMode,
        pendingSteps: Int?
    ) {
        self.id = id
        self.title = title
        self.visibility = visibility
        self.revision = revision
        self.lastEditor = lastEditor
        self.lastActivity = lastActivity
        self.syncMode = syncMode
        self.pendingSteps = pendingSteps
    }

    /// 沒有標題時的顯示名稱。
    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名工作區" : trimmed
    }
}

/// 工作區可見性。`private` 是私人工作區；其他值照原字串顯示。
public enum WorkspaceVisibility: Sendable, Hashable {
    case `private`
    case shared
    case other(String)
    case unknown

    public init(rawValue: String?) {
        switch rawValue?.lowercased() {
        case nil, "": self = .unknown
        case "private": self = .private
        case "shared", "public", "team": self = .shared
        case let value?: self = .other(value)
        }
    }

    public var isPrivate: Bool {
        if case .private = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .private: return "私人"
        case .shared: return "共用"
        case .other(let value): return value
        case .unknown: return "未標示"
        }
    }
}

/// 工作區保存策略（`ai_hub.workspace_sync_policy`）。
public enum SyncMode: Sendable, Hashable {
    /// 只在使用者授權時保存 checkpoint。
    case manual
    /// AI 在重大進度後主動提出 checkpoint，仍需客戶端核准。
    case milestone
    case other(String)
    case unset

    public init(rawValue: String?) {
        switch rawValue?.lowercased() {
        case nil, "": self = .unset
        case "manual": self = .manual
        case "milestone": self = .milestone
        case let value?: self = .other(value)
        }
    }

    public var label: String {
        switch self {
        case .manual: return "手動保存"
        case .milestone: return "里程碑保存"
        case .other(let value): return value
        case .unset: return "未設定"
        }
    }

    public var explanation: String {
        switch self {
        case .manual: return "只在你授權時保存 checkpoint。"
        case .milestone: return "AI 在獲授權的重大進度後提出 checkpoint，仍需客戶端核准；不會在背景保存所有聊天。"
        case .other: return "伺服器回傳了這個 App 還不認得的保存模式。"
        case .unset: return "這個工作區還沒有保存策略。"
        }
    }

    public var systemImage: String {
        switch self {
        case .manual: return "hand.raised"
        case .milestone: return "flag.checkered"
        case .other: return "questionmark.circle"
        case .unset: return "minus.circle"
        }
    }
}
