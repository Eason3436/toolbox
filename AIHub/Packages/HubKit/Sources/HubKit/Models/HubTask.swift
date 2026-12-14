import Foundation

/// Hub 共用任務（overview 的 `tasks`，最多最近 100 筆）。MVP 只顯示，不能 claim、handoff 或完成。
public struct HubTask: Decodable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String
    public var title: String
    public var status: TaskStatus
    /// nil 代表未指派。
    public var assignedAgent: String?
    public var revision: Int?
    public var updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, title, status, revision
        case assignedAgent = "assigned_agent"
        case updatedAt = "updated_at"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = container.lossyString(forKey: .id) else {
            throw DecodingError.keyNotFound(CodingKeys.id, .init(codingPath: container.codingPath, debugDescription: "Task id missing"))
        }
        self.id = id
        title = container.lossyString(forKey: .title) ?? ""
        status = TaskStatus(rawValue: container.lossyString(forKey: .status) ?? "")
        assignedAgent = container.lossyString(forKey: .assignedAgent).flatMap { $0.isEmpty ? nil : $0 }
        revision = container.lossyInt(forKey: .revision)
        updatedAt = container.lossyDate(forKey: .updatedAt)
    }

    public init(id: String, title: String, status: TaskStatus, assignedAgent: String?, revision: Int?, updatedAt: Date?) {
        self.id = id
        self.title = title
        self.status = status
        self.assignedAgent = assignedAgent
        self.revision = revision
        self.updatedAt = updatedAt
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名任務" : trimmed
    }
}

/// 任務狀態。保留原始字串；不認得的狀態有 fallback，不會被當成某個已知狀態。
public struct TaskStatus: Sendable, Hashable, Comparable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue.trimmingCharacters(in: .whitespaces)
    }

    public enum Kind: Sendable, Hashable {
        case pending, claimed, inProgress, waiting, blocked, handedOff, completed, failed, cancelled, unknown
    }

    public var kind: Kind {
        switch rawValue.lowercased().replacingOccurrences(of: "-", with: "_") {
        case "pending", "open", "todo", "queued", "new": return .pending
        case "claimed", "assigned": return .claimed
        case "in_progress", "running", "active", "working": return .inProgress
        case "waiting", "awaiting_confirmation", "waiting_confirmation", "needs_confirmation", "awaiting_review",
             "needs_review", "pending_review", "in_review", "review", "awaiting_user", "waiting_for_user":
            return .waiting
        case "blocked", "on_hold": return .blocked
        case "handed_off", "handoff", "handed_over": return .handedOff
        case "completed", "done", "finished", "resolved": return .completed
        case "failed", "error": return .failed
        case "cancelled", "canceled", "abandoned": return .cancelled
        default: return .unknown
        }
    }

    /// 顯示用文字。不認得的狀態直接顯示原字串，並在畫面加上「未知狀態」說明。
    public var label: String {
        switch kind {
        case .pending: return "待處理"
        case .claimed: return "已認領"
        case .inProgress: return "進行中"
        case .waiting: return "等待確認"
        case .blocked: return "受阻"
        case .handedOff: return "已交接"
        case .completed: return "已完成"
        case .failed: return "失敗"
        case .cancelled: return "已取消"
        case .unknown: return rawValue.isEmpty ? "未標示" : rawValue
        }
    }

    public var systemImage: String {
        switch kind {
        case .pending: return "circle.dashed"
        case .claimed: return "person.crop.circle.badge.checkmark"
        case .inProgress: return "circle.lefthalf.filled"
        case .waiting: return "hourglass"
        case .blocked: return "exclamationmark.octagon"
        case .handedOff: return "arrow.triangle.swap"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.octagon"
        case .cancelled: return "slash.circle"
        case .unknown: return "questionmark.circle"
        }
    }

    public var isKnown: Bool { kind != .unknown }

    var sortOrder: Int {
        switch kind {
        case .inProgress: return 0
        case .claimed: return 1
        case .pending: return 2
        case .waiting: return 3
        case .blocked: return 4
        case .handedOff: return 5
        case .failed: return 6
        case .completed: return 7
        case .cancelled: return 8
        case .unknown: return 9
        }
    }

    public static func < (lhs: TaskStatus, rhs: TaskStatus) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.rawValue < rhs.rawValue
    }
}
