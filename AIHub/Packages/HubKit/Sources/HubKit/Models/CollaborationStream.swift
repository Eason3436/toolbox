import Foundation

/// 協作動態（Collaboration Stream）：把幾個共用任務的時間軸與交接紀錄合成一條動態。
/// 這裡只有伺服器已記錄的事件；AI 之間的訊息要等通訊中心開放 API 才有，不從任務推測訊息。
public struct StreamEvent: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case created, claimed, progress, decision, status, handoff, checkpoint, requeue, comment, other

        public var label: String {
            switch self {
            case .created: return "建立"
            case .claimed: return "認領"
            case .progress: return "進度"
            case .decision: return "決定"
            case .status: return "狀態"
            case .handoff: return "交接"
            case .checkpoint: return "存檔"
            case .requeue: return "重新開放"
            case .comment: return "備註"
            case .other: return "紀錄"
            }
        }

        public var systemImage: String {
            switch self {
            case .created: return "plus.circle"
            case .claimed: return "person.crop.circle.badge.checkmark"
            case .progress: return "chart.bar"
            case .decision: return "signpost.right"
            case .status: return "circle.lefthalf.filled"
            case .handoff: return "arrow.triangle.swap"
            case .checkpoint: return "square.and.arrow.down"
            case .requeue: return "arrow.uturn.backward.circle"
            case .comment: return "text.bubble"
            case .other: return "circle"
            }
        }

        public init(raw: String?, hasStatus: Bool) {
            switch raw?.lowercased().replacingOccurrences(of: "-", with: "_") {
            case "create", "created", "new", "discover", "discovered": self = .created
            case "claim", "claimed", "lease", "assigned": self = .claimed
            case "progress", "update", "updated", "step", "work": self = .progress
            case "decision", "decide", "decided": self = .decision
            case "status", "status_change", "state", "transition": self = .status
            case "handoff", "handed_off", "handover", "transfer": self = .handoff
            case "checkpoint", "save_checkpoint", "snapshot", "save": self = .checkpoint
            case "requeue", "reopen", "reopened", "requeued": self = .requeue
            case "comment", "note", "message", "remark": self = .comment
            default: self = hasStatus ? .status : .other
            }
        }
    }

    public var id: String
    public var taskID: String
    public var taskTitle: String
    public var taskStatus: TaskStatus
    public var at: Date?
    public var agent: String?
    /// 交接的接手者。
    public var target: String?
    public var kind: Kind
    public var text: String
    public var status: TaskStatus?

    public init(id: String, taskID: String, taskTitle: String, taskStatus: TaskStatus, at: Date?, agent: String?, target: String? = nil,
                kind: Kind, text: String, status: TaskStatus? = nil) {
        self.id = id
        self.taskID = taskID
        self.taskTitle = taskTitle
        self.taskStatus = taskStatus
        self.at = at
        self.agent = agent
        self.target = target
        self.kind = kind
        self.text = text
        self.status = status
    }

    /// 任務現在在等使用者（等待確認）。
    public var taskNeedsUser: Bool { taskStatus.kind == .waiting }

    public func involves(agentNamed name: String) -> Bool {
        for raw in [agent, target] {
            if let raw, AgentIdentity(raw).displayName == name { return true }
        }
        return false
    }
}

public enum CollaborationStream {
    /// 交接紀錄和時間軸上的交接事件時間差在這之內、而且是同一個 Agent，就當成同一件事（留交接紀錄）。
    static let duplicateWindow: TimeInterval = 5

    /// 新的在前；沒有時間的放最後（同一任務內保持原順序）。
    public static func events(from details: [CollaborationTaskDetail]) -> [StreamEvent] {
        var events: [StreamEvent] = []
        var seenTasks = Set<String>()
        for detail in details where seenTasks.insert(detail.task.id).inserted {
            let task = detail.task
            for handoff in detail.handoffs {
                let text = handoff.note ?? "交接任務"
                events.append(StreamEvent(
                    id: "\(task.id)|handoff|\(handoff.id)", taskID: task.id, taskTitle: task.displayTitle, taskStatus: task.status,
                    at: handoff.at, agent: handoff.from, target: handoff.to, kind: .handoff, text: text
                ))
            }
            for entry in detail.timeline {
                let kind = StreamEvent.Kind(raw: entry.kind, hasStatus: entry.status != nil)
                if kind == .handoff, isDuplicate(entry, of: detail.handoffs) { continue }
                events.append(StreamEvent(
                    id: "\(task.id)|entry|\(entry.id)", taskID: task.id, taskTitle: task.displayTitle, taskStatus: task.status,
                    at: entry.at, agent: entry.agent, kind: kind, text: entry.text, status: entry.status
                ))
            }
        }
        return events.enumerated().sorted { lhs, rhs in
            switch (lhs.element.at, rhs.element.at) {
            case let (l?, r?) where l != r: return l > r
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    static func isDuplicate(_ entry: TaskTimelineEntry, of handoffs: [TaskHandoff]) -> Bool {
        guard let at = entry.at else { return false }
        return handoffs.contains { handoff in
            guard let handoffAt = handoff.at, abs(handoffAt.timeIntervalSince(at)) <= duplicateWindow else { return false }
            guard let agent = entry.agent, let from = handoff.from else { return true }
            return agent.caseInsensitiveCompare(from) == .orderedSame
        }
    }

    /// 依 Agent 篩選（發出或接手的）。nil＝全部。
    public static func filter(_ events: [StreamEvent], agent: String?) -> [StreamEvent] {
        guard let agent else { return events }
        return events.filter { $0.involves(agentNamed: agent) }
    }

    /// 動態裡出現的 Agent（顯示名稱，排序）。
    public static func agents(in events: [StreamEvent]) -> [String] {
        var names = Set<String>()
        for event in events {
            for raw in [event.agent, event.target] {
                if let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    names.insert(AgentIdentity(raw).displayName)
                }
            }
        }
        return names.sorted()
    }

    /// 要讀詳情的任務：最近更新的在前，最多 limit 個。
    public static func recentTasks(_ tasks: [CollaborationTask], limit: Int) -> [CollaborationTask] {
        var seen = Set<String>()
        let unique = tasks.filter { seen.insert($0.id).inserted }
        let ordered = unique.enumerated().sorted { lhs, rhs in
            switch (lhs.element.updatedAt, rhs.element.updatedAt) {
            case let (l?, r?) where l != r: return l > r
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
        return Array(ordered.prefix(max(0, limit)))
    }
}
