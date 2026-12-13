import Foundation

// 跨 AI 共用任務中心（ai-hub-ios V5：collaboration_tasks、task_detail、task_requeue）。
// checkpoint 的欄位可能還沒填；缺的就顯示「還沒有紀錄」，不推算、不補進度。

/// 作業有沒有繳交（跟「成果完成」分開）。
public struct SubmissionStatus: Sendable, Hashable {
    public let rawValue: String

    public enum Kind: Sendable, Hashable {
        case submitted, notSubmitted, notRequired, unknown
    }

    public init?(raw: String?) {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        rawValue = raw
    }

    public var kind: Kind {
        switch rawValue.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_") {
        case "submitted", "turned_in", "handed_in", "delivered", "sent", "done", "已繳交", "已交": return .submitted
        case "not_submitted", "unsubmitted", "pending", "draft", "not_yet", "todo", "未繳交", "未交": return .notSubmitted
        case "not_required", "n/a", "na", "none", "不需繳交": return .notRequired
        default: return .unknown
        }
    }

    public var label: String {
        switch kind {
        case .submitted: return "已繳交"
        case .notSubmitted: return "未繳交"
        case .notRequired: return "不需繳交"
        case .unknown: return rawValue
        }
    }
}

/// 完成進度：伺服器給什麼就顯示什麼（數量或比例），沒有就是 nil。
public struct TaskProgress: Sendable, Hashable {
    public var completed: Int?
    public var total: Int?
    /// 0…1。
    public var fraction: Double?

    public init(completed: Int? = nil, total: Int? = nil, fraction: Double? = nil) {
        self.completed = completed
        self.total = total
        self.fraction = fraction
    }

    /// 畫進度條用的比例。
    public var displayFraction: Double? {
        if let fraction { return min(max(fraction, 0), 1) }
        if let completed, let total, total > 0 { return min(max(Double(completed) / Double(total), 0), 1) }
        return nil
    }

    static func parse(_ reader: JSONReader) -> TaskProgress? {
        if let nested = reader.reader("progress") {
            let completed = nested.int("completed", "done", "completed_steps")
            let total = nested.int("total", "steps", "total_steps")
            let fraction = nested.double("fraction", "ratio").map(Self.normalized) ?? nested.double("percent", "percentage").map { $0 / 100 }
            if completed != nil || total != nil || fraction != nil {
                return TaskProgress(completed: completed, total: total, fraction: fraction)
            }
        }
        if let value = reader.double("progress") {
            return TaskProgress(fraction: normalized(value))
        }
        if let percent = reader.double("progress_percent", "percent_complete") {
            return TaskProgress(fraction: percent / 100)
        }
        let completed = reader.int("completed_count", "completed_steps_count", "done_count")
        let total = reader.int("total_count", "step_count", "steps_count", "total_steps")
        if completed != nil || total != nil {
            return TaskProgress(completed: completed, total: total)
        }
        return nil
    }

    /// 大於 1 的當成百分比。
    static func normalized(_ value: Double) -> Double {
        value > 1 ? value / 100 : value
    }
}

/// 列表上的交接狀態。
public struct TaskHandoffState: Sendable, Hashable {
    public var status: String?
    public var toAgent: String?
    public var fromAgent: String?
    public var count: Int?
    public var at: Date?

    public init(status: String? = nil, toAgent: String? = nil, fromAgent: String? = nil, count: Int? = nil, at: Date? = nil) {
        self.status = status
        self.toAgent = toAgent
        self.fromAgent = fromAgent
        self.count = count
        self.at = at
    }

    static func parse(_ reader: JSONReader) -> TaskHandoffState? {
        let nested = reader.reader("handoff", "last_handoff", "latest_handoff")
        let state = TaskHandoffState(
            status: reader.string("handoff_status", "handoff_state") ?? nested?.string("status", "state"),
            toAgent: reader.string("handed_off_to", "handoff_to") ?? nested?.string("to_agent", "to", "target_agent"),
            fromAgent: reader.string("handed_off_from", "handoff_from") ?? nested?.string("from_agent", "from", "source_agent"),
            count: reader.int("handoff_count", "handoffs_count"),
            at: reader.date("handed_off_at", "last_handoff_at") ?? nested?.date("created_at", "at", "handed_off_at")
        )
        if state.status == nil, state.toAgent == nil, state.fromAgent == nil, (state.count ?? 0) == 0, state.at == nil { return nil }
        return state
    }
}

/// 共用任務（列表與詳情共用）。
public struct CollaborationTask: Decodable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var status: TaskStatus
    public var revision: Int?
    public var category: String?
    public var dueAt: Date?
    public var summary: String?
    /// 原始要求。
    public var request: String?
    /// 目前負責的 Agent。
    public var owner: String?
    /// 發現（建立）這個任務的 Agent 或人。
    public var discoverer: String?
    public var progress: TaskProgress?
    public var handoff: TaskHandoffState?
    public var submission: SubmissionStatus?
    public var workspaceID: String?
    public var createdAt: Date?
    public var updatedAt: Date?
    /// 伺服器明確說能不能重新開放；沒說是 nil（改看狀態）。
    public var canRequeue: Bool?

    public init(
        id: String, title: String, status: TaskStatus, revision: Int? = nil, category: String? = nil, dueAt: Date? = nil,
        summary: String? = nil, request: String? = nil, owner: String? = nil, discoverer: String? = nil,
        progress: TaskProgress? = nil, handoff: TaskHandoffState? = nil, submission: SubmissionStatus? = nil,
        workspaceID: String? = nil, createdAt: Date? = nil, updatedAt: Date? = nil, canRequeue: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.revision = revision
        self.category = category
        self.dueAt = dueAt
        self.summary = summary
        self.request = request
        self.owner = owner
        self.discoverer = discoverer
        self.progress = progress
        self.handoff = handoff
        self.submission = submission
        self.workspaceID = workspaceID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.canRequeue = canRequeue
    }

    public init(from decoder: any Decoder) throws {
        let reader = try JSONReader.root(from: decoder, expecting: "task")
        guard let task = CollaborationTask(reader: reader) else {
            throw DecodingError.keyNotFound(DynamicKey("id"), .init(codingPath: decoder.codingPath, debugDescription: "task id missing"))
        }
        self = task
    }

    init?(reader: JSONReader) {
        guard let id = reader.string("id", "task_id") else { return nil }
        self.id = id
        title = reader.string("title", "name") ?? ""
        status = TaskStatus(rawValue: reader.string("status", "state") ?? "")
        revision = reader.int("revision", "version")
        category = reader.string("category", "type", "kind")
        dueAt = reader.date("due_at", "due", "deadline", "due_date")
        summary = reader.string("summary", "description_summary")
        request = reader.string("original_request", "request", "description", "prompt", "instructions", "body")
        owner = reader.string("assigned_agent", "owner", "assignee", "claimed_by", "current_agent", "responsible_agent")
        discoverer = reader.string("discovered_by", "created_by", "reporter", "creator", "source_agent", "found_by")
        progress = TaskProgress.parse(reader)
        handoff = TaskHandoffState.parse(reader)
        submission = SubmissionStatus(raw: reader.string("submission_status", "submission"))
        workspaceID = reader.string("workspace_id", "workspace")
        createdAt = reader.date("created_at")
        updatedAt = reader.date("updated_at", "last_activity", "last_activity_at")
        canRequeue = reader.bool("can_requeue", "requeueable", "can_reopen")
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名任務" : trimmed
    }

    /// 可以重新開放給 AI 認領：只有等待中、有版本號的任務；伺服器明確說不行時也不行。
    public var isRequeueable: Bool {
        guard status.kind == .waiting, revision != nil else { return false }
        return canRequeue ?? true
    }

    public var isFinished: Bool {
        switch status.kind {
        case .completed, .cancelled: return true
        default: return false
        }
    }
}

/// `collaboration_tasks` 的回應。
public struct CollaborationTaskList: Decodable, Sendable, Equatable {
    public var tasks: [CollaborationTask]
    public var total: Int?
    public var nextOffset: Int?
    public var skippedItemCount: Int

    public init(tasks: [CollaborationTask], total: Int?, nextOffset: Int?, skippedItemCount: Int = 0) {
        self.tasks = tasks
        self.total = total
        self.nextOffset = nextOffset
        self.skippedItemCount = skippedItemCount
    }

    public init(from decoder: any Decoder) throws {
        let root = try JSONReader.root(from: decoder, expecting: "collaboration tasks")
        guard let items = root.array("tasks", "items", "results") else {
            throw DecodingError.keyNotFound(DynamicKey("tasks"), .init(codingPath: decoder.codingPath, debugDescription: "tasks missing"))
        }
        var tasks: [CollaborationTask] = []
        var seen = Set<String>()
        var skipped = 0
        for item in items {
            if let task = JSONReader(item).flatMap(CollaborationTask.init(reader:)) {
                if seen.insert(task.id).inserted { tasks.append(task) }
            } else {
                skipped += 1
            }
        }
        self.tasks = tasks
        skippedItemCount = skipped
        total = root.int("total", "count")
        nextOffset = root.int("next_offset", "nextOffset")
    }
}

/// 清單裡的一項（已完成工作、待完成事項）。
public struct TaskChecklistItem: Sendable, Hashable {
    public var text: String
    public var agent: String?
    public var at: Date?

    public init(text: String, agent: String? = nil, at: Date? = nil) {
        self.text = text
        self.agent = agent
        self.at = at
    }

    static func list(_ value: JSONValue?) -> [TaskChecklistItem] {
        guard let items = value?.arrayValue else {
            if let text = JSONReader.text(value) { return [TaskChecklistItem(text: text)] }
            return []
        }
        return items.compactMap { item in
            if let text = JSONReader.text(item) { return TaskChecklistItem(text: text) }
            guard let reader = JSONReader(item),
                  let text = reader.string("text", "title", "description", "step", "name", "summary", "content")
            else { return nil }
            return TaskChecklistItem(
                text: text,
                agent: reader.string("agent", "actor", "by", "owner", "completed_by"),
                at: reader.date("at", "completed_at", "created_at", "updated_at")
            )
        }
    }
}

/// 某個 AI 做的決定。
public struct TaskDecision: Sendable, Hashable {
    public var text: String
    public var reason: String?
    public var agent: String?
    public var at: Date?

    static func list(_ value: JSONValue?) -> [TaskDecision] {
        guard let items = value?.arrayValue else {
            if let text = JSONReader.text(value) { return [TaskDecision(text: text)] }
            return []
        }
        return items.compactMap { item in
            if let text = JSONReader.text(item) { return TaskDecision(text: text) }
            guard let reader = JSONReader(item),
                  let text = reader.string("decision", "text", "title", "summary", "content", "description")
            else { return nil }
            return TaskDecision(
                text: text,
                reason: reader.string("reason", "rationale", "why", "note"),
                agent: reader.string("agent", "actor", "by", "decided_by"),
                at: reader.date("at", "decided_at", "created_at")
            )
        }
    }

    public init(text: String, reason: String? = nil, agent: String? = nil, at: Date? = nil) {
        self.text = text
        self.reason = reason
        self.agent = agent
        self.at = at
    }
}

/// 資源連結。只有 http／https 的才當成連結；其他照文字顯示。
public struct TaskResource: Sendable, Hashable {
    public var title: String
    public var url: URL?
    public var kind: String?
    public var note: String?

    public init(title: String, url: URL? = nil, kind: String? = nil, note: String? = nil) {
        self.title = title
        self.url = url
        self.kind = kind
        self.note = note
    }

    static func list(_ value: JSONValue?) -> [TaskResource] {
        guard let items = value?.arrayValue else {
            if let text = JSONReader.text(value) { return [TaskResource(title: text, url: SafeLink.url(from: text))] }
            return []
        }
        return items.compactMap { item in
            if let text = JSONReader.text(item) {
                return TaskResource(title: text, url: SafeLink.url(from: text))
            }
            guard let reader = JSONReader(item) else { return nil }
            let rawURL = reader.string("url", "href", "link", "source_url")
            let url = rawURL.flatMap(SafeLink.url(from:))
            guard let title = reader.string("title", "name", "label", "text") ?? rawURL else { return nil }
            return TaskResource(title: title, url: url, kind: reader.string("type", "kind"), note: reader.string("note", "description", "summary"))
        }
    }
}

/// 任務的檢查點（工作快照）。每個欄位都可能還沒填。
public struct TaskCheckpoint: Sendable, Hashable {
    public var category: String?
    public var dueAt: Date?
    public var summary: String?
    public var completedSteps: [TaskChecklistItem]
    public var decisions: [TaskDecision]
    public var resources: [TaskResource]
    public var nextSteps: [TaskChecklistItem]
    public var submission: SubmissionStatus?
    public var workspaceID: String?
    public var revision: Int?
    public var savedAt: Date?
    public var agent: String?

    public init(
        category: String? = nil, dueAt: Date? = nil, summary: String? = nil, completedSteps: [TaskChecklistItem] = [],
        decisions: [TaskDecision] = [], resources: [TaskResource] = [], nextSteps: [TaskChecklistItem] = [],
        submission: SubmissionStatus? = nil, workspaceID: String? = nil, revision: Int? = nil, savedAt: Date? = nil, agent: String? = nil
    ) {
        self.category = category
        self.dueAt = dueAt
        self.summary = summary
        self.completedSteps = completedSteps
        self.decisions = decisions
        self.resources = resources
        self.nextSteps = nextSteps
        self.submission = submission
        self.workspaceID = workspaceID
        self.revision = revision
        self.savedAt = savedAt
        self.agent = agent
    }

    init(reader: JSONReader) {
        // 檢查點可能把內容放在 snapshot／data 裡。
        let inner = reader.reader("snapshot", "data", "content") ?? reader
        func pick<T>(_ read: (JSONReader) -> T?) -> T? { read(inner) ?? read(reader) }
        category = pick { $0.string("category") }
        dueAt = pick { $0.date("due_at", "due", "deadline") }
        summary = pick { $0.string("summary") }
        completedSteps = TaskChecklistItem.list(inner.value("completed_steps", "completed", "done") ?? reader.value("completed_steps"))
        decisions = TaskDecision.list(inner.value("decisions") ?? reader.value("decisions"))
        resources = TaskResource.list(inner.value("resources", "links", "sources") ?? reader.value("resources"))
        nextSteps = TaskChecklistItem.list(inner.value("next_steps", "todo", "remaining") ?? reader.value("next_steps"))
        submission = SubmissionStatus(raw: pick { $0.string("submission_status", "submission") })
        workspaceID = pick { $0.string("workspace_id") }
        revision = reader.int("revision", "checkpoint_revision")
        savedAt = reader.date("created_at", "saved_at", "updated_at")
        agent = reader.string("agent", "actor", "saved_by", "created_by")
    }

    /// 什麼都沒填。
    public var isEmpty: Bool {
        category == nil && dueAt == nil && summary == nil && completedSteps.isEmpty && decisions.isEmpty
            && resources.isEmpty && nextSteps.isEmpty && submission == nil && workspaceID == nil
    }
}

/// 時間軸上的一筆（進度、決定、狀態變化）。
public struct TaskTimelineEntry: Sendable, Hashable, Identifiable {
    public var id: String
    public var at: Date?
    public var agent: String?
    public var kind: String?
    public var text: String
    public var status: TaskStatus?

    public init(id: String, at: Date?, agent: String?, kind: String?, text: String, status: TaskStatus? = nil) {
        self.id = id
        self.at = at
        self.agent = agent
        self.kind = kind
        self.text = text
        self.status = status
    }

    init?(reader: JSONReader, index: Int) {
        let status = reader.string("status", "to_status", "new_status").map(TaskStatus.init(rawValue:))
        let kind = reader.string("kind", "type", "event", "action")
        guard let text = reader.string("text", "message", "summary", "note", "description", "title", "content")
                ?? status.map({ "狀態改為「\($0.label)」" })
                ?? kind
        else { return nil }
        id = reader.string("id") ?? "entry-\(index)"
        at = reader.date("at", "created_at", "occurred_at", "timestamp", "updated_at")
        agent = reader.string("agent", "actor", "by", "author", "created_by")
        self.kind = kind
        self.text = text
        self.status = status
    }
}

/// 一次交接。
public struct TaskHandoff: Sendable, Hashable, Identifiable {
    public var id: String
    public var from: String?
    public var to: String?
    public var at: Date?
    public var note: String?
    public var status: String?

    public init(id: String, from: String?, to: String?, at: Date?, note: String? = nil, status: String? = nil) {
        self.id = id
        self.from = from
        self.to = to
        self.at = at
        self.note = note
        self.status = status
    }

    init?(reader: JSONReader, index: Int) {
        let from = reader.string("from_agent", "from", "source_agent", "handed_off_by")
        let to = reader.string("to_agent", "to", "target_agent", "assigned_to")
        let note = reader.string("note", "summary", "reason", "message", "context")
        guard from != nil || to != nil || note != nil else { return nil }
        id = reader.string("id") ?? "handoff-\(index)"
        self.from = from
        self.to = to
        self.note = note
        at = reader.date("created_at", "at", "handed_off_at")
        status = reader.string("status", "state")
    }
}

/// `task_detail` 的回應。
public struct CollaborationTaskDetail: Decodable, Sendable, Equatable {
    public var task: CollaborationTask
    public var checkpoint: TaskCheckpoint?
    /// 新的在前；沒有時間的放最後。
    public var timeline: [TaskTimelineEntry]
    /// 新的在前。
    public var handoffs: [TaskHandoff]

    public init(task: CollaborationTask, checkpoint: TaskCheckpoint?, timeline: [TaskTimelineEntry], handoffs: [TaskHandoff]) {
        self.task = task
        self.checkpoint = checkpoint
        self.timeline = Self.sorted(timeline, by: \.at)
        self.handoffs = Self.sorted(handoffs, by: \.at)
    }

    public init(from decoder: any Decoder) throws {
        let root = try JSONReader.root(from: decoder, expecting: "task detail")
        guard let taskReader = root.reader("task"), let task = CollaborationTask(reader: taskReader) else {
            throw DecodingError.keyNotFound(DynamicKey("task"), .init(codingPath: decoder.codingPath, debugDescription: "task missing"))
        }
        let checkpoint = root.reader("checkpoint", "latest_checkpoint").map(TaskCheckpoint.init(reader:))
        let timeline = (root.array("timeline", "events") ?? []).enumerated().compactMap { index, item in
            JSONReader(item).flatMap { TaskTimelineEntry(reader: $0, index: index) }
        }
        let handoffs = (root.array("handoffs", "handoff_history") ?? []).enumerated().compactMap { index, item in
            JSONReader(item).flatMap { TaskHandoff(reader: $0, index: index) }
        }
        self.init(task: task, checkpoint: checkpoint, timeline: timeline, handoffs: handoffs)
    }

    static func sorted<T>(_ items: [T], by date: KeyPath<T, Date?>) -> [T] {
        items.enumerated().sorted { lhs, rhs in
            switch (lhs.element[keyPath: date], rhs.element[keyPath: date]) {
            case let (l?, r?): return l == r ? lhs.offset < rhs.offset : l > r
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    /// 截止日：任務本身的，沒有就看檢查點。
    public var dueAt: Date? { task.dueAt ?? checkpoint?.dueAt }
    public var category: String? { task.category ?? checkpoint?.category }
    public var summary: String? { checkpoint?.summary ?? task.summary }
    public var submission: SubmissionStatus? { checkpoint?.submission ?? task.submission }
    public var workspaceID: String? { checkpoint?.workspaceID ?? task.workspaceID }
}

/// `collaboration_tasks` 的查詢條件。
public struct TaskListQuery: Sendable, Hashable {
    public var query: String
    public var limit: Int
    public var offset: Int
    public var status: String?

    public static let pageSize = 30

    public init(query: String = "", limit: Int = TaskListQuery.pageSize, offset: Int = 0, status: String? = nil) {
        self.query = query
        self.limit = limit
        self.offset = offset
        self.status = status
    }

    public var arguments: [String: JSONValue] {
        var args: [String: JSONValue] = [
            "query": .string(query.trimmingCharacters(in: .whitespacesAndNewlines)),
            "limit": .number(Double(max(1, min(limit, 100)))),
            "offset": .number(Double(max(0, offset))),
        ]
        if let status, !status.isEmpty { args["status"] = .string(status) }
        return args
    }

    public func page(at offset: Int) -> TaskListQuery {
        var copy = self
        copy.offset = offset
        return copy
    }
}

/// 把等待中的任務重新開放（回到 pending）。
public struct TaskRequeueRequest: Sendable, Hashable {
    public var taskID: String
    public var expectedRevision: Int

    public init(taskID: String, expectedRevision: Int) {
        self.taskID = taskID
        self.expectedRevision = expectedRevision
    }

    public var arguments: [String: JSONValue] {
        ["task_id": .string(taskID), "expected_revision": .number(Double(expectedRevision))]
    }

    public func validationIssue() -> String? {
        taskID.isEmpty ? "缺少任務 ID。" : nil
    }
}

/// 任務總覽的分區（依截止日與狀態，全部用伺服器資料算）。
public enum TaskCenterSection: String, Sendable, CaseIterable, Identifiable {
    case today, dueSoon, unclaimed, inProgress, waiting, completed

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .today: return "今日任務"
        case .dueSoon: return "即將截止"
        case .unclaimed: return "待認領"
        case .inProgress: return "進行中"
        case .waiting: return "等待確認"
        case .completed: return "已完成"
        }
    }

    public var systemImage: String {
        switch self {
        case .today: return "sun.max"
        case .dueSoon: return "calendar.badge.clock"
        case .unclaimed: return "tray"
        case .inProgress: return "circle.lefthalf.filled"
        case .waiting: return "hourglass"
        case .completed: return "checkmark.circle"
        }
    }

    /// 即將截止：今天之後 7 天內。
    public static let dueSoonDays = 7

    /// 一個任務可以同時在「今日／即將截止」和狀態分區。
    public static func sections(for task: CollaborationTask, now: Date, calendar: Calendar) -> [TaskCenterSection] {
        var result: [TaskCenterSection] = []
        if !task.isFinished, let due = task.dueAt {
            let startOfToday = calendar.startOfDay(for: now)
            let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now
            let limit = calendar.date(byAdding: .day, value: dueSoonDays + 1, to: startOfToday) ?? now
            if due < startOfTomorrow {
                result.append(.today) // 含已逾期
            } else if due < limit {
                result.append(.dueSoon)
            }
        }
        switch task.status.kind {
        case .pending:
            result.append(.unclaimed)
        case .claimed, .inProgress, .handedOff, .blocked:
            result.append(.inProgress)
        case .waiting:
            result.append(.waiting)
        case .completed:
            result.append(.completed)
        case .failed, .cancelled, .unknown:
            break
        }
        return result
    }

    public static func isOverdue(_ task: CollaborationTask, now: Date) -> Bool {
        guard let due = task.dueAt, !task.isFinished else { return false }
        return due < now
    }
}
