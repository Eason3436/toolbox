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
    /// 等待原因（checkpoint 有結構化欄位才有）。
    public var waitingReason: WaitingReason?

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
        waitingReason = WaitingReason(reader: inner) ?? WaitingReason(reader: reader)
    }

    /// 什麼都沒填。
    public var isEmpty: Bool {
        category == nil && dueAt == nil && summary == nil && completedSteps.isEmpty && decisions.isEmpty
            && resources.isEmpty && nextSteps.isEmpty && submission == nil && workspaceID == nil
    }
}

/// 等待的原因。只有伺服器有明確的結構化欄位（`waiting_reason` 等）才分類；沒有就是 nil＝「等待中」，
/// 不假設是在等使用者核准。
public enum WaitingReason: Sendable, Hashable {
    case user
    case resource
    case agent
    case other(String)

    public init?(raw: String?) {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        switch raw.lowercased().replacingOccurrences(of: "-", with: "_") {
        case "user", "owner", "human", "user_confirmation", "user_confirm", "confirmation", "needs_user", "approval",
             "user_approval", "owner_action", "user_action", "等待使用者確認":
            self = .user
        case "resource", "resources", "permission", "permissions", "access", "credential", "credentials", "quota",
             "auth", "authorization", "等待資源", "等待權限":
            self = .resource
        case "agent", "ai", "other_agent", "another_agent", "other_ai", "handoff", "等待其他 ai":
            self = .agent
        default:
            self = .other(raw)
        }
    }

    public var label: String {
        switch self {
        case .user: return "等待使用者確認"
        case .resource: return "等待資源或權限"
        case .agent: return "等待其他 AI"
        case .other(let raw): return "等待中（\(raw)）"
        }
    }

    static let keys = ["waiting_reason", "wait_reason", "waiting_for", "waiting_on", "blocked_reason", "blocked_on"]

    init?(reader: JSONReader) {
        self.init(raw: reader.string(in: Self.keys))
    }
}

/// 時間軸上的一筆（一個版本的事件：建立、認領、進度、交接、等待、完成、重新開放…）。
public struct TaskTimelineEntry: Sendable, Hashable, Identifiable {
    public var id: String
    /// 事件時間（後端的 `recorded_at` 等）。沒有就是 nil，畫面寫「沒有時間紀錄」，不拿現在時間代替。
    public var at: Date?
    /// 做這件事的 Agent。
    public var agent: String?
    /// 原始的事件種類字串（`event_type`／`kind`…）。
    public var kind: String?
    /// 顯示用的主要文字：明確的訊息，沒有就是這一版的摘要，再沒有就是事件或狀態說明。
    public var text: String
    public var status: TaskStatus?
    /// 這筆事件對應的任務版本（revision）。
    public var revision: Int?
    /// 這一版 checkpoint 自己的摘要（不是最新的摘要）。
    public var summary: String?
    /// 明確寫在事件上的訊息（message／note…），跟摘要分開。
    public var note: String?
    /// 交接事件的接手者（伺服器有明確欄位才有，不推測）。
    public var target: String?
    /// 等待原因（伺服器有結構化欄位才有）。
    public var waitingReason: WaitingReason?

    public init(id: String, at: Date?, agent: String?, kind: String?, text: String, status: TaskStatus? = nil,
                revision: Int? = nil, summary: String? = nil, note: String? = nil, target: String? = nil,
                waitingReason: WaitingReason? = nil) {
        self.id = id
        self.at = at
        self.agent = agent
        self.kind = kind
        self.text = text
        self.status = status
        self.revision = revision
        self.summary = summary
        self.note = note
        self.target = target
        self.waitingReason = waitingReason
    }

    init?(reader: JSONReader, index: Int) {
        let checkpoint = reader.reader("checkpoint", "checkpoint_snapshot", "snapshot")
        let status = reader.string("status", "to_status", "new_status", "task_status").map(TaskStatus.init(rawValue:))
        let kind = reader.string("event_type", "kind", "type", "event", "action")
        let note = reader.string("text", "message", "note", "description", "content", "comment")
        let summary = reader.string("summary") ?? checkpoint?.string("summary")
        let revision = reader.int("revision", "task_revision", "version")
        let eventKind = TaskEventKind(raw: kind, status: status)
        guard let text = Self.fallbackText(note: note, summary: summary, eventKind: eventKind, status: status, kind: kind, revision: revision)
        else { return nil }
        id = reader.string("id", "event_id") ?? revision.map { "rev-\($0)" } ?? "entry-\(index)"
        at = reader.date("recorded_at", "at", "created_at", "occurred_at", "timestamp", "event_at", "updated_at")
        // 做事的 Agent：先看明確的 actor 欄位；交接事件看交出的一方。
        // `assigned_agent` 是這一版的負責人，交接時可能已經是接手者，所以交接事件不用它。
        let actor = reader.string("agent", "actor", "agent_id", "actor_id", "by", "author", "created_by", "updated_by", "claimed_by")
        if eventKind == .handoff {
            agent = reader.string("from_agent", "from", "source_agent", "handed_off_by") ?? actor
            target = reader.string("to_agent", "to", "target_agent", "handoff_to")
        } else {
            agent = actor ?? reader.string("assigned_agent", "owner")
            target = nil
        }
        self.kind = kind
        self.text = text
        self.status = status
        self.revision = revision
        self.summary = summary
        self.note = note
        waitingReason = WaitingReason(reader: reader) ?? checkpoint.flatMap(WaitingReason.init(reader:))
    }

    private static func fallbackText(note: String?, summary: String?, eventKind: TaskEventKind, status: TaskStatus?,
                                     kind: String?, revision: Int?) -> String? {
        if let note { return note }
        if let summary { return summary }
        if eventKind != .other { return eventKind.sentence }
        if let status { return "狀態改為「\(status.label)」" }
        if let kind { return kind }
        if let revision { return "第 \(revision) 版" }
        return nil
    }

    /// 這筆事件的種類（依 `event_type`，沒有才看狀態）。
    public var eventKind: TaskEventKind { TaskEventKind(raw: kind, status: status) }
}

/// 任務事件的種類：動態頁與任務詳情共用。
public enum TaskEventKind: String, Sendable, Hashable, CaseIterable {
    case created, claimed, progress, decision, checkpoint, handoff, waiting, completed, requeue, status, comment, other

    public var label: String {
        switch self {
        case .created: return "建立"
        case .claimed: return "認領"
        case .progress: return "進度更新"
        case .decision: return "決定"
        case .checkpoint: return "存檔"
        case .handoff: return "交接"
        case .waiting: return "等待中"
        case .completed: return "完成"
        case .requeue: return "重新開放"
        case .status: return "狀態變更"
        case .comment: return "備註"
        case .other: return "紀錄"
        }
    }

    /// 沒有其他文字時的說明。
    public var sentence: String {
        switch self {
        case .created: return "建立任務"
        case .claimed: return "認領任務"
        case .progress: return "更新進度"
        case .decision: return "做了決定"
        case .checkpoint: return "保存存檔點"
        case .handoff: return "交接任務"
        case .waiting: return "改為等待中"
        case .completed: return "完成任務"
        case .requeue: return "重新開放給 AI 認領"
        case .status: return "狀態變更"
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
        case .checkpoint: return "square.and.arrow.down"
        case .handoff: return "arrow.triangle.swap"
        case .waiting: return "hourglass"
        case .completed: return "checkmark.circle"
        case .requeue: return "arrow.uturn.backward.circle"
        case .status: return "circle.lefthalf.filled"
        case .comment: return "text.bubble"
        case .other: return "circle"
        }
    }

    /// 重大事件：動態分組時不會被收起來。
    public var isMajor: Bool {
        switch self {
        case .created, .handoff, .waiting, .completed, .requeue: return true
        default: return false
        }
    }

    /// 先看事件種類；認不得時用狀態推（等待、完成、其他狀態）。
    public init(raw: String?, status: TaskStatus?) {
        switch raw?.lowercased().replacingOccurrences(of: "-", with: "_").trimmingCharacters(in: .whitespaces) {
        case "create", "created", "new", "discover", "discovered", "task_created", "create_task": self = .created
        case "claim", "claimed", "lease", "leased", "assigned", "claim_task", "task_claimed": self = .claimed
        case "progress", "update", "updated", "step", "work", "update_task", "task_updated", "running", "checkpoint_update":
            self = .progress
        case "decision", "decide", "decided": self = .decision
        case "checkpoint", "save_checkpoint", "snapshot", "save", "saved": self = .checkpoint
        case "handoff", "handed_off", "handover", "transfer", "handoff_task", "released", "release": self = .handoff
        case "waiting", "wait", "awaiting", "awaiting_confirmation", "needs_review", "blocked_on_user": self = .waiting
        case "complete", "completed", "done", "finished", "task_completed": self = .completed
        case "requeue", "reopen", "reopened", "requeued", "requeue_task": self = .requeue
        case "status", "status_change", "status_changed", "state", "transition": self = Self.fromStatus(status) ?? .status
        case "comment", "note", "message", "remark": self = .comment
        default: self = Self.fromStatus(status) ?? .other
        }
    }

    static func fromStatus(_ status: TaskStatus?) -> TaskEventKind? {
        guard let status else { return nil }
        switch status.kind {
        case .waiting: return .waiting
        case .completed: return .completed
        case .claimed: return .claimed
        case .handedOff: return .handoff
        default: return .status
        }
    }
}

/// 時間軸整理：依版本由舊到新比對摘要，沒變的摘要不當成新成果。
public enum TaskTimeline {
    /// 每筆事件的摘要跟「前一版（較舊）」比是不是新的。key 是事件 id。
    /// 沒有摘要的事件不在結果裡；同一版的多筆事件只看第一筆。
    public static func changedSummaries(_ entries: [TaskTimelineEntry]) -> [String: Bool] {
        let oldestFirst = entries.enumerated().sorted { lhs, rhs in
            let l = lhs.element, r = rhs.element
            if let a = l.revision, let b = r.revision, a != b { return a < b }
            switch (l.at, r.at) {
            case let (a?, b?) where a != b: return a < b
            default: return lhs.offset > rhs.offset // 原本是新的在前
            }
        }.map(\.element)
        var result: [String: Bool] = [:]
        var previous: String?
        for entry in oldestFirst {
            guard let summary = entry.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty else { continue }
            result[entry.id] = summary != previous
            previous = summary
        }
        return result
    }

    /// 新的在前。每一筆都有版本號時依版本號（時間缺漏或無效也排得對）；否則依時間，沒有時間的放最後。
    public static func newestFirst(_ entries: [TaskTimelineEntry]) -> [TaskTimelineEntry] {
        if !entries.isEmpty, entries.allSatisfy({ $0.revision != nil }) {
            return entries.enumerated().sorted { lhs, rhs in
                let a = lhs.element.revision ?? 0, b = rhs.element.revision ?? 0
                return a == b ? lhs.offset < rhs.offset : a > b
            }.map(\.element)
        }
        return CollaborationTaskDetail.sorted(entries, by: \.at)
    }

    /// 時間軸上的交接事件（伺服器的交接紀錄是空的時候，用來說明「只有事件」）。
    public static func handoffEvents(_ entries: [TaskTimelineEntry]) -> [TaskTimelineEntry] {
        entries.filter { $0.eventKind == .handoff }
    }
}

/// 一次交接。除了誰交給誰，伺服器有給的話也帶著當時傳遞的資料（檔案、來源、事實、決定、待辦）
/// 和交接當時的 checkpoint；沒有給就是空的，畫面要說「這筆交接沒有附傳遞資料」，不拿目前的 checkpoint 冒充。
public struct TaskHandoff: Sendable, Hashable, Identifiable {
    public var id: String
    public var from: String?
    public var to: String?
    public var at: Date?
    public var note: String?
    public var status: String?
    /// 交接時傳遞的資料。
    public var items: [HandoffItem]
    /// 交接當時的 checkpoint（伺服器有存才有）。
    public var checkpoint: TaskCheckpoint?

    public init(id: String, from: String?, to: String?, at: Date?, note: String? = nil, status: String? = nil,
                items: [HandoffItem] = [], checkpoint: TaskCheckpoint? = nil) {
        self.id = id
        self.from = from
        self.to = to
        self.at = at
        self.note = note
        self.status = status
        self.items = items
        self.checkpoint = checkpoint
    }

    init?(reader: JSONReader, index: Int) {
        let from = reader.string("from_agent", "from", "source_agent", "handed_off_by")
        let to = reader.string("to_agent", "to", "target_agent", "assigned_to")
        let note = reader.string("note", "summary", "reason", "message", "context")
        let items = HandoffItem.parse(reader)
        guard from != nil || to != nil || note != nil || !items.isEmpty else { return nil }
        id = reader.string("id") ?? "handoff-\(index)"
        self.from = from
        self.to = to
        self.note = note
        self.items = items
        at = reader.date("created_at", "at", "handed_off_at")
        status = reader.string("status", "state")
        let snapshot = reader.reader("checkpoint", "checkpoint_snapshot", "snapshot").map(TaskCheckpoint.init(reader:))
        checkpoint = snapshot?.isEmpty == false ? snapshot : nil
    }

    /// 有沒有附傳遞資料（項目或當時的 checkpoint）。
    public var hasCarriedData: Bool {
        !items.isEmpty || checkpoint != nil
    }

    /// 交接時遺失（沒傳過去）的項目。
    public var lostItems: [HandoffItem] { items.filter(\.lost) }

    public var carriedItems: [HandoffItem] { items.filter { !$0.lost } }

    /// 交接已經結束（接受、完成、拒絕、取消）。沒寫狀態的當成還在等。
    public var isSettled: Bool {
        guard let status = status?.lowercased() else { return false }
        return ["accepted", "completed", "done", "rejected", "declined", "cancelled", "canceled", "expired"].contains(status)
    }
}

/// 交接時傳遞的一項資料。
public struct HandoffItem: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case file, source, fact, decision, step, note, other

        public var label: String {
            switch self {
            case .file: return "檔案"
            case .source: return "來源"
            case .fact: return "事實"
            case .decision: return "決定"
            case .step: return "待辦"
            case .note: return "備註"
            case .other: return "其他"
            }
        }

        public var systemImage: String {
            switch self {
            case .file: return "doc"
            case .source: return "link"
            case .fact: return "lightbulb"
            case .decision: return "signpost.right"
            case .step: return "circle.dashed"
            case .note: return "text.bubble"
            case .other: return "square.dashed"
            }
        }

        init(raw: String?) {
            switch raw?.lowercased().replacingOccurrences(of: "-", with: "_") {
            case "file", "files", "artifact", "artifacts", "attachment", "attachments", "document", "doc": self = .file
            case "source", "sources", "link", "links", "url", "resource", "resources", "reference", "references": self = .source
            case "fact", "facts", "memory", "memories", "context", "finding", "findings": self = .fact
            case "decision", "decisions": self = .decision
            case "step", "steps", "next_step", "next_steps", "todo", "task", "tasks", "remaining": self = .step
            case "note", "notes", "comment", "comments", "message", "open_issue", "open_issues", "issue", "issues": self = .note
            default: self = .other
            }
        }
    }

    public var kind: Kind
    public var text: String
    public var url: URL?
    /// 交接時遺失（沒有傳過去）。
    public var lost: Bool
    public var lostReason: String?

    public init(kind: Kind, text: String, url: URL? = nil, lost: Bool = false, lostReason: String? = nil) {
        self.kind = kind
        self.text = text
        self.url = url
        self.lost = lost
        self.lostReason = lostReason
    }

    /// 從交接紀錄讀出傳遞資料：items 陣列（每項有 kind）、payload／context 物件裡的分類清單、
    /// 交接層的 next_steps／decisions／resources，以及 lost_items（遺失的）。
    static func parse(_ reader: JSONReader) -> [HandoffItem] {
        var result: [HandoffItem] = []
        let listKeys = ["items", "carried_items", "handoff_items", "context_items", "payload_items", "carried"]
        let groupedKeys = ["files", "artifacts", "attachments", "sources", "resources", "facts", "decisions", "next_steps", "open_issues", "notes"]
        let lostKeys = ["lost_items", "lost", "missing_items", "dropped_items", "missing"]

        func collect(from container: JSONReader) {
            for key in listKeys {
                if let array = container.object[key]?.arrayValue {
                    result += array.compactMap { item(from: $0, defaultKind: nil, lost: false) }
                }
            }
            for key in groupedKeys {
                if let array = container.object[key]?.arrayValue {
                    result += array.compactMap { item(from: $0, defaultKind: Kind(raw: key), lost: false) }
                }
            }
            for key in lostKeys {
                if let array = container.object[key]?.arrayValue {
                    result += array.compactMap { item(from: $0, defaultKind: nil, lost: true) }
                }
            }
        }

        collect(from: reader)
        for key in ["payload", "context", "data", "transfer"] {
            if let nested = reader.reader(key) { collect(from: nested) }
            if let array = reader.object[key]?.arrayValue {
                result += array.compactMap { item(from: $0, defaultKind: nil, lost: false) }
            }
        }
        var seen = Set<String>()
        return result.filter { seen.insert("\($0.kind.rawValue)|\($0.text)|\($0.lost)").inserted }
    }

    static func item(from value: JSONValue, defaultKind: Kind?, lost: Bool) -> HandoffItem? {
        if let text = JSONReader.text(value) {
            return HandoffItem(kind: defaultKind ?? .other, text: text, url: SafeLink.url(from: text), lost: lost)
        }
        guard let reader = JSONReader(value) else { return nil }
        let rawURL = reader.string("url", "href", "link", "path", "source_url")
        guard let text = reader.string("text", "title", "name", "label", "value", "summary", "description", "content", "decision", "step") ?? rawURL else {
            return nil
        }
        let kind = reader.string("kind", "type", "category").map { Kind(raw: $0) } ?? defaultKind ?? .other
        let isLost = lost || reader.bool("lost", "missing", "dropped") == true
        return HandoffItem(
            kind: kind,
            text: text,
            url: rawURL.flatMap(SafeLink.url(from:)),
            lost: isLost,
            lostReason: isLost ? reader.string("lost_reason", "reason", "why") : nil
        )
    }
}

/// 交接接力：依時間先後串成 A → B → C（同一個 Agent 連續出現只算一次）。
public enum HandoffRelay {
    public static func chain(_ handoffs: [TaskHandoff]) -> [String] {
        // 詳情裡新的在前；接力要舊的在前。
        let ordered = CollaborationTaskDetail.sorted(handoffs, by: \.at).reversed()
        var chain: [String] = []
        func add(_ agent: String?) {
            guard let agent = agent?.trimmingCharacters(in: .whitespacesAndNewlines), !agent.isEmpty else { return }
            if chain.last?.caseInsensitiveCompare(agent) != .orderedSame { chain.append(agent) }
        }
        for handoff in ordered {
            add(handoff.from)
            add(handoff.to)
        }
        return chain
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
    /// 歷次 checkpoint（新的在前）。伺服器沒提供這個欄位時是 nil（只有最新的 checkpoint），不是「沒有歷史」。
    public var checkpointHistory: [TaskCheckpoint]?

    public init(task: CollaborationTask, checkpoint: TaskCheckpoint?, timeline: [TaskTimelineEntry], handoffs: [TaskHandoff],
                checkpointHistory: [TaskCheckpoint]? = nil) {
        self.task = task
        self.checkpoint = checkpoint
        self.timeline = TaskTimeline.newestFirst(timeline)
        self.handoffs = Self.sorted(handoffs, by: \.at)
        self.checkpointHistory = checkpointHistory.map(Self.newestCheckpointsFirst)
    }

    /// 依版本號（沒有就依存檔時間）新的在前。
    static func newestCheckpointsFirst(_ items: [TaskCheckpoint]) -> [TaskCheckpoint] {
        items.enumerated().sorted { lhs, rhs in
            let l = lhs.element, r = rhs.element
            if let a = l.revision, let b = r.revision, a != b { return a > b }
            switch (l.savedAt, r.savedAt) {
            case let (a?, b?) where a != b: return a > b
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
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
        let history = root.array("checkpoints", "checkpoint_history", "checkpoint_versions", "checkpoint_revisions").map { items in
            items.compactMap { JSONReader($0).map(TaskCheckpoint.init(reader:)) }
                .filter { !$0.isEmpty || $0.revision != nil || $0.savedAt != nil }
        }
        self.init(task: task, checkpoint: checkpoint, timeline: timeline, handoffs: handoffs, checkpointHistory: history)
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
