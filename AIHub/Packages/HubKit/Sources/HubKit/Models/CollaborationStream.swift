import Foundation

/// 協作動態（Collaboration Stream）：把幾個共用任務的時間軸與交接紀錄合成一條動態。
/// 這裡只有伺服器已記錄的事件；AI 之間的訊息要等通訊中心開放 API 才有，不從任務推測訊息。
public struct StreamEvent: Sendable, Hashable, Identifiable {
    public typealias Kind = TaskEventKind

    /// 事件從哪裡來：交接紀錄（handoffs）或任務時間軸（timeline）。
    public enum Source: String, Sendable, Hashable {
        case handoffRecord, timeline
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
    public var revision: Int?
    /// 這一版的摘要有沒有比前一版新（nil＝這筆沒有摘要）。沒變的摘要不當成新成果。
    public var summaryChanged: Bool?
    public var waitingReason: WaitingReason?
    public var source: Source

    public init(id: String, taskID: String, taskTitle: String, taskStatus: TaskStatus, at: Date?, agent: String?, target: String? = nil,
                kind: Kind, text: String, status: TaskStatus? = nil, revision: Int? = nil, summaryChanged: Bool? = nil,
                waitingReason: WaitingReason? = nil, source: Source = .timeline) {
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
        self.revision = revision
        self.summaryChanged = summaryChanged
        self.waitingReason = waitingReason
        self.source = source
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
                    at: handoff.at, agent: handoff.from, target: handoff.to, kind: .handoff, text: text, source: .handoffRecord
                ))
            }
            let changed = TaskTimeline.changedSummaries(detail.timeline)
            for entry in detail.timeline {
                let kind = entry.eventKind
                if kind == .handoff, isDuplicate(entry, of: detail.handoffs) { continue }
                let summaryChanged = changed[entry.id]
                // 摘要跟上一版一樣、又沒有自己的訊息：文字改成事件說明，不把舊摘要當成新成果。
                let text = (summaryChanged == false && entry.note == nil) ? kind.sentence : entry.text
                events.append(StreamEvent(
                    id: "\(task.id)|entry|\(entry.id)", taskID: task.id, taskTitle: task.displayTitle, taskStatus: task.status,
                    at: entry.at, agent: entry.agent, target: entry.target, kind: kind, text: text, status: entry.status,
                    revision: entry.revision, summaryChanged: summaryChanged, waitingReason: entry.waitingReason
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

    /// 動態分組：同一任務、同一 Agent、連續而且都不是重大事件的才收成一組；
    /// 不同 Agent 或重大事件（建立、交接、等待、完成、重新開放）一定自己一列。
    public static func grouped(_ events: [StreamEvent]) -> [StreamGroup] {
        var groups: [StreamGroup] = []
        for event in events {
            if var last = groups.last, last.canAbsorb(event) {
                last.events.append(event)
                groups[groups.count - 1] = last
            } else {
                groups.append(StreamGroup(events: [event]))
            }
        }
        return groups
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

/// 動態的一列：一筆事件，或同任務同 Agent 連續的幾筆一般事件。
public struct StreamGroup: Sendable, Hashable, Identifiable {
    /// 新的在前（跟動態一樣）。第一筆是代表。
    public var events: [StreamEvent]

    public init(events: [StreamEvent]) {
        self.events = events
    }

    public var id: String { events.first?.id ?? "" }
    public var lead: StreamEvent { events[0] }
    public var isGroup: Bool { events.count > 1 }

    func canAbsorb(_ event: StreamEvent) -> Bool {
        let lead = lead
        guard !lead.kind.isMajor, !event.kind.isMajor, lead.taskID == event.taskID else { return false }
        guard let a = lead.agent, let b = event.agent else { return false }
        // 完整 ID 相同才算同一個 Agent，不因名稱相似合併。
        return a == b && lead.target == nil && event.target == nil
    }
}
