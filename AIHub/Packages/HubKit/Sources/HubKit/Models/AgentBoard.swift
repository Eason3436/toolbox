import Foundation

// Agent 收件匣（看板）與 Agent 看板：全部用伺服器的共用任務與 Agent 設定算。
// `enabled` 是後端設定、不是在線；心跳時間有才顯示。不推測誰在線、誰在忙。

/// 看板的欄位（跟任務中心的狀態分區一致）。
public enum TaskBoardColumn: String, Sendable, CaseIterable, Identifiable {
    case unclaimed, active, waiting, done, stopped, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .unclaimed: return "待認領"
        case .active: return "進行中"
        case .waiting: return "等待確認"
        case .done: return "已完成"
        case .stopped: return "失敗／取消"
        case .other: return "其他狀態"
        }
    }

    public var systemImage: String {
        switch self {
        case .unclaimed: return "tray"
        case .active: return "circle.lefthalf.filled"
        case .waiting: return "hourglass"
        case .done: return "checkmark.circle"
        case .stopped: return "xmark.octagon"
        case .other: return "questionmark.circle"
        }
    }

    /// 沒有任務時也顯示的欄位。
    public var isAlwaysShown: Bool {
        switch self {
        case .unclaimed, .active, .waiting, .done: return true
        case .stopped, .other: return false
        }
    }

    public static func column(for status: TaskStatus) -> TaskBoardColumn {
        switch status.kind {
        case .pending: return .unclaimed
        case .claimed, .inProgress, .handedOff, .blocked: return .active
        case .waiting: return .waiting
        case .completed: return .done
        case .failed, .cancelled: return .stopped
        case .unknown: return .other
        }
    }
}

public enum TaskBoard {
    public struct Column: Sendable, Hashable, Identifiable {
        public var column: TaskBoardColumn
        public var tasks: [CollaborationTask]
        public var id: String { column.rawValue }
    }

    /// 依狀態分欄。欄內：有期限的先（近的在前），再依更新時間（新的在前）。
    public static func columns(_ tasks: [CollaborationTask]) -> [Column] {
        var buckets: [TaskBoardColumn: [CollaborationTask]] = [:]
        var seen = Set<String>()
        for task in tasks where seen.insert(task.id).inserted {
            buckets[TaskBoardColumn.column(for: task.status), default: []].append(task)
        }
        return TaskBoardColumn.allCases.compactMap { column in
            let items = buckets[column] ?? []
            guard column.isAlwaysShown || !items.isEmpty else { return nil }
            return Column(column: column, tasks: sorted(items))
        }
    }

    public static func sorted(_ tasks: [CollaborationTask]) -> [CollaborationTask] {
        tasks.enumerated().sorted { lhs, rhs in
            let l = lhs.element, r = rhs.element
            switch (l.dueAt, r.dueAt) {
            case let (a?, b?) where a != b: return a < b
            case (.some, nil): return true
            case (nil, .some): return false
            default:
                switch (l.updatedAt, r.updatedAt) {
                case let (a?, b?) where a != b: return a > b
                case (.some, nil): return true
                case (nil, .some): return false
                default: return lhs.offset < rhs.offset
                }
            }
        }.map(\.element)
    }
}

/// Agent 看板的一列：一個品牌（Claude 的 claude／claude_code／duet 是同一列）或一個不認得的完整 ID。
public struct AgentBoardRow: Sendable, Hashable, Identifiable {
    /// 顯示用的 Agent 原字串（群組裡最短的登記 ID，或任務上寫的名字）。
    public var agent: String
    /// 後端登記的 Agent（overview 的 agents）；同品牌有多個連線時是代表的那一個。nil＝只出現在任務上、沒有登記。
    public var registered: HubAgent?
    /// 同一個品牌底下所有登記的連線（各自的啟用狀態、權限不合併）。
    public var members: [HubAgent]
    /// 目前負責的任務（已載入的）。
    public var tasks: [CollaborationTask]
    /// 交接給這個 Agent、還沒接手的任務。
    public var incomingHandoffs: [CollaborationTask]

    public var id: String { AgentIdentity(agent).canonicalKey }

    public init(agent: String, registered: HubAgent?, members: [HubAgent]? = nil, tasks: [CollaborationTask],
                incomingHandoffs: [CollaborationTask] = []) {
        self.agent = agent
        self.registered = registered
        self.members = members ?? registered.map { [$0] } ?? []
        self.tasks = tasks
        self.incomingHandoffs = incomingHandoffs
    }

    public func count(_ column: TaskBoardColumn) -> Int {
        tasks.filter { TaskBoardColumn.column(for: $0.status) == column }.count
    }

    /// 有任何一個連線是啟用的（啟用≠在線）。
    public var anyEnabled: Bool { members.contains(where: \.enabled) }

    /// 還在手上的（進行中、等待確認），依期限與更新時間排序。
    public var openTasks: [CollaborationTask] {
        TaskBoard.sorted(tasks.filter {
            let column = TaskBoardColumn.column(for: $0.status)
            return column == .active || column == .waiting
        })
    }

    /// 已載入任務裡最近一次更新（不是在線時間）。
    public var lastTaskActivity: Date? {
        tasks.compactMap(\.updatedAt).max()
    }
}

/// Agent 看板：每個 Agent 的任務與狀態。
public struct AgentBoard: Sendable, Hashable {
    public var rows: [AgentBoardRow]
    /// 沒有負責 Agent 的任務（待認領）。
    public var unassigned: [CollaborationTask]
    /// 算進來的任務數（已載入的共用任務）。
    public var taskCount: Int

    /// 後端登記的 Agent 依原本順序（同品牌併成一列）在前，只出現在任務上的 Agent 依名稱排在後面。
    /// 分組用 Agent Registry 的 `canonicalKey`：品牌相同才同一列，不認得的只認完整 ID。
    public static func build(agents: [HubAgent], tasks: [CollaborationTask]) -> AgentBoard {
        var registeredRows: [String: AgentBoardRow] = [:]
        var order: [String] = []
        for group in AgentGroup.group(agents, id: \.id) {
            let primary = group.members.first { $0.id == group.identity.raw } ?? group.members[0]
            registeredRows[group.id] = AgentBoardRow(agent: primary.id, registered: primary, members: group.members, tasks: [])
            order.append(group.id)
        }
        var extraRows: [String: AgentBoardRow] = [:]
        var unassigned: [CollaborationTask] = []
        var seen = Set<String>()

        func key(for raw: String) -> String { AgentIdentity(raw).canonicalKey }

        func add(_ task: CollaborationTask, to raw: String, incoming: Bool) {
            let rowKey = key(for: raw)
            if registeredRows[rowKey] != nil {
                if incoming { registeredRows[rowKey]?.incomingHandoffs.append(task) } else { registeredRows[rowKey]?.tasks.append(task) }
            } else {
                var row = extraRows[rowKey] ?? AgentBoardRow(agent: raw, registered: nil, tasks: [])
                if incoming { row.incomingHandoffs.append(task) } else { row.tasks.append(task) }
                extraRows[rowKey] = row
            }
        }

        for task in tasks where seen.insert(task.id).inserted {
            if let owner = task.owner?.trimmingCharacters(in: .whitespacesAndNewlines), !owner.isEmpty {
                add(task, to: owner, incoming: false)
            } else {
                unassigned.append(task)
            }
            // 交接給別人、對方還沒接手（負責人已經是對方時就算在對方的任務裡，不重複列）。
            if let handoff = task.handoff, isPending(handoff), let to = handoff.toAgent?.trimmingCharacters(in: .whitespacesAndNewlines),
               !to.isEmpty, task.owner.map({ key(for: $0) }) != key(for: to) {
                add(task, to: to, incoming: true)
            }
        }

        var rows = order.compactMap { registeredRows[$0] }
        rows += extraRows.keys.sorted().compactMap { extraRows[$0] }
        return AgentBoard(rows: rows, unassigned: TaskBoard.sorted(unassigned), taskCount: seen.count)
    }

    /// 任務上的名字對到後端登記的 Agent：先比完整 id（不分大小寫）；
    /// 對不到時，同一種 Agent（例如 dot_cloud → Dot）只有一個登記時才算同一個。
    public static func matchingAgent(_ raw: String, in agents: [HubAgent]) -> HubAgent? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = agents.first(where: { $0.id.caseInsensitiveCompare(trimmed) == .orderedSame }) { return exact }
        let kind = AgentIdentity(trimmed).kind
        guard kind != .unknown, kind != .user else { return nil }
        let sameKind = agents.filter { AgentIdentity($0.id).kind == kind }
        return sameKind.count == 1 ? sameKind[0] : nil
    }

    /// 交接還沒結束（接受、完成、拒絕、取消都算結束）。沒寫狀態的當成還在等。
    static func isPending(_ handoff: TaskHandoffState) -> Bool {
        guard let status = handoff.status?.lowercased() else { return true }
        let closed = ["accepted", "completed", "done", "rejected", "declined", "cancelled", "canceled", "expired"]
        return !closed.contains(status)
    }
}
