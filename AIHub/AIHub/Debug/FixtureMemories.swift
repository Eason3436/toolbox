#if DEBUG
import Foundation
import HubKit

/// 只在 DEBUG：記憶、記憶圖譜、共用任務的虛構後端（UI 測試與預覽用）。
/// 跟真的 API 一樣檢查 expected_revision（不符回 409）、request_key 重送不重複建立、
/// 不能把記憶改成共用、只有等待中的任務能重新開放。Release 不會編進這個檔案。
final class FixtureCollabBackend: @unchecked Sendable {
    private struct StoredMemory {
        var record: MemoryRecord
        var versions: [MemoryVersion]
        var summaries: [MemoryVersionSummary]
    }

    private struct StoredTask {
        var task: CollaborationTask
        var checkpoint: TaskCheckpoint?
        var timeline: [TaskTimelineEntry]
        var handoffs: [TaskHandoff]
        var checkpointHistory: [TaskCheckpoint]?
    }

    private let lock = NSLock()
    private var memories: [String: StoredMemory] = [:]
    private var links: [MemoryLink] = []
    private var tasks: [String: StoredTask] = [:]
    private var taskOrder: [String] = []
    private var requestKeys: [String: String] = [:]
    private var writes = 0
    private let conflictOnFirstWrite: Bool
    /// 記憶庫與權限（FixtureMemoryAccess.swift）；nil＝舊後端。
    let access: FixtureMemoryAccess?

    init(conflictOnFirstWrite: Bool, supportsLibraries: Bool, now: Date = .now) {
        self.conflictOnFirstWrite = conflictOnFirstWrite
        access = supportsLibraries ? FixtureMemoryAccess(conflictOnFirstWrite: conflictOnFirstWrite) : nil
        for seed in FixtureCollabData.memories(now: now) {
            memories[seed.record.id] = StoredMemory(record: seed.record, versions: seed.versions, summaries: seed.summaries)
        }
        links = FixtureCollabData.links
        for seed in FixtureCollabData.tasks(now: now) {
            tasks[seed.task.id] = StoredTask(
                task: seed.task, checkpoint: seed.checkpoint, timeline: seed.timeline, handoffs: seed.handoffs, checkpointHistory: seed.checkpointHistory
            )
            taskOrder.append(seed.task.id)
        }
    }

    // MARK: - 記憶

    func list(_ query: MemoryListQuery) -> MemoryListResponse {
        lock.withLock { () -> MemoryListResponse in
            let all: [MemoryRecord] = memories.values.map(\.record)
            let matched: [MemoryRecord] = all
                .filter { (record: MemoryRecord) -> Bool in Self.listIncludes(record, query: query) && inLibrary(record.id, query.libraryID) }
                .sorted(by: Self.newerFirst)
            let slice: [MemoryRecord] = Array(matched.dropFirst(query.offset).prefix(query.limit))
            let page: [MemoryRecord] = slice.map { withLibrary(Self.listed($0)) }
            let end: Int = query.offset + query.limit
            let next: Int? = end < matched.count ? end : nil
            return MemoryListResponse(memories: page, total: matched.count, nextOffset: next, sources: groups(archived: query.archived))
        }
    }

    private func inLibrary(_ memoryID: String, _ libraryID: String?) -> Bool {
        guard let libraryID, let access else { return true }
        return access.library(of: memoryID) == libraryID
    }

    private func withLibrary(_ record: MemoryRecord) -> MemoryRecord {
        var record = record
        record.libraryID = access?.library(of: record.id)
        return record
    }

    /// 沒有封存的記憶 ID（算各記憶庫筆數）。
    func activeIDs() -> [String] {
        lock.withLock { memories.values.filter { !$0.record.archived }.map(\.record.id) }
    }

    private static func listIncludes(_ record: MemoryRecord, query: MemoryListQuery) -> Bool {
        if record.archived != query.archived { return false }
        if let scope = query.scope, record.scope != scope { return false }
        if let visibility = query.visibility, record.visibility != visibility { return false }
        let text = query.query.lowercased()
        if text.isEmpty { return true }
        let fields: [String] = [record.title, record.content ?? "", record.searchTags ?? ""]
        return fields.contains { (field: String) -> Bool in field.lowercased().contains(text) }
    }

    private static func newerFirst(_ lhs: MemoryRecord, _ rhs: MemoryRecord) -> Bool {
        let left: Date = lhs.updatedAt ?? .distantPast
        let right: Date = rhs.updatedAt ?? .distantPast
        return left > right
    }

    /// 列表跟伺服器一樣不帶全文，只有摘要。
    private static func listed(_ record: MemoryRecord) -> MemoryRecord {
        var listed = record
        listed.excerpt = MarkdownText.plain(record.content ?? "", limit: 120)
        listed.content = nil
        return listed
    }

    private func groups(archived: Bool) -> [MemoryScopeGroup] {
        var counts: [String: Int] = [:]
        for stored in memories.values where stored.record.archived == archived {
            if let scope = stored.record.scope { counts[scope, default: 0] += 1 }
        }
        return counts.keys.sorted().map { MemoryScopeGroup(scope: $0, title: FixtureCollabData.scopeTitles[$0], count: counts[$0]) }
    }

    func detail(id: String, revision: Int?) throws(HubAPIError) -> MemoryDetail {
        let result: Result<MemoryDetail, HubAPIError> = lock.withLock {
            guard let stored = memories[id] else { return .failure(.forbidden(serverMessage: "memory not found")) }
            let shown = revision ?? stored.record.revision
            let version = stored.versions.first { $0.revision == shown }
            if revision != nil, version == nil { return .failure(.badRequest(serverMessage: "revision not found")) }
            return .success(MemoryDetail(memory: withLibrary(stored.record), version: version, versions: stored.summaries))
        }
        return try result.get()
    }

    func create(_ request: MemoryCreate) throws(HubAPIError) -> HubWriteResult {
        let result: Result<HubWriteResult, HubAPIError> = lock.withLock {
            if let existing = requestKeys[request.requestKey] {
                return .success(HubWriteResult(id: existing, revision: memories[existing]?.record.revision))
            }
            writes += 1
            let id = UUID().uuidString.lowercased()
            let now = Date.now
            let fields = request.fields
            let record = MemoryRecord(
                id: id, memoryKey: "fixture-\(writes)", title: fields.title, content: fields.content,
                searchTags: fields.searchTags.isEmpty ? nil : fields.searchTags, visibility: fields.visibility,
                scope: "app", revision: 1, updatedAt: now, createdAt: now
            )
            memories[id] = StoredMemory(
                record: record,
                versions: [MemoryVersion(revision: 1, title: fields.title, content: fields.content, searchTags: fields.searchTags, visibility: fields.visibility, createdAt: now, actor: "fixture.user@example.com")],
                summaries: [MemoryVersionSummary(revision: 1, createdAt: now, actor: "fixture.user@example.com", action: "create")]
            )
            requestKeys[request.requestKey] = id
            if let libraryID = request.libraryID { access?.assign(id, to: libraryID) }
            return .success(HubWriteResult(id: id, revision: 1))
        }
        return try result.get()
    }

    func update(_ request: MemoryUpdate) throws(HubAPIError) -> HubWriteResult {
        let result: Result<HubWriteResult, HubAPIError> = lock.withLock {
            guard var stored = memories[request.memoryID] else { return .failure(.forbidden(serverMessage: "memory not found")) }
            writes += 1
            if conflictOnFirstWrite, writes == 1 {
                // 模擬另一個 AI 剛好也改了這筆記憶。
                stored = bumped(stored, title: stored.record.title, content: (stored.record.content ?? "") + "\n\n（虛構：另一個 AI 補上的一行）", tags: stored.record.searchTags, visibility: stored.record.visibility, actor: "claude", action: "update", restoredFrom: nil)
                memories[request.memoryID] = stored
            }
            guard stored.record.revision == request.expectedRevision else { return .failure(.conflict(serverMessage: "revision mismatch")) }
            if stored.record.archived { return .failure(.badRequest(serverMessage: "memory is archived")) }
            if request.fields.visibility == .shared, stored.record.visibility != .shared {
                return .failure(.forbidden(serverMessage: "cannot widen visibility to shared"))
            }
            let fields = request.fields
            stored = bumped(stored, title: fields.title, content: fields.content, tags: fields.searchTags, visibility: fields.visibility, actor: "fixture.user@example.com", action: "update", restoredFrom: nil)
            memories[request.memoryID] = stored
            return .success(HubWriteResult(id: request.memoryID, revision: stored.record.revision))
        }
        return try result.get()
    }

    func archive(_ request: MemoryArchiveRequest) throws(HubAPIError) -> HubWriteResult {
        let result: Result<HubWriteResult, HubAPIError> = lock.withLock {
            guard var stored = memories[request.memoryID] else { return .failure(.forbidden(serverMessage: "memory not found")) }
            writes += 1
            guard stored.record.revision == request.expectedRevision else { return .failure(.conflict(serverMessage: "revision mismatch")) }
            stored = bumped(stored, title: stored.record.title, content: stored.record.content ?? "", tags: stored.record.searchTags, visibility: stored.record.visibility, actor: "fixture.user@example.com", action: request.archived ? "archive" : "unarchive", restoredFrom: nil)
            stored.record.archived = request.archived
            stored.record.archivedAt = request.archived ? .now : nil
            memories[request.memoryID] = stored
            return .success(HubWriteResult(id: request.memoryID, revision: stored.record.revision))
        }
        return try result.get()
    }

    func restore(_ request: MemoryRestoreRequest) throws(HubAPIError) -> HubWriteResult {
        let result: Result<HubWriteResult, HubAPIError> = lock.withLock {
            guard var stored = memories[request.memoryID] else { return .failure(.forbidden(serverMessage: "memory not found")) }
            writes += 1
            guard stored.record.revision == request.expectedRevision else { return .failure(.conflict(serverMessage: "revision mismatch")) }
            guard let old = stored.versions.first(where: { $0.revision == request.revision }) else {
                return .failure(.badRequest(serverMessage: "revision not found"))
            }
            // 還原：內容換成舊版，分享範圍維持目前的。
            stored = bumped(stored, title: old.title ?? stored.record.title, content: old.content ?? "", tags: old.searchTags, visibility: stored.record.visibility, actor: "fixture.user@example.com", action: "restore", restoredFrom: request.revision)
            memories[request.memoryID] = stored
            return .success(HubWriteResult(id: request.memoryID, revision: stored.record.revision))
        }
        return try result.get()
    }

    private func bumped(_ stored: StoredMemory, title: String, content: String, tags: String?, visibility: MemoryVisibility?, actor: String, action: String, restoredFrom: Int?) -> StoredMemory {
        var stored = stored
        let now = Date.now
        let next = (stored.record.revision ?? 0) + 1
        stored.record.title = title
        stored.record.content = content
        stored.record.searchTags = (tags?.isEmpty ?? true) ? nil : tags
        stored.record.visibility = visibility
        stored.record.revision = next
        stored.record.updatedAt = now
        stored.versions.append(MemoryVersion(revision: next, title: title, content: content, searchTags: tags, visibility: visibility, createdAt: now, actor: actor))
        stored.summaries.insert(MemoryVersionSummary(revision: next, createdAt: now, actor: actor, action: action, visibility: visibility, restoredFrom: restoredFrom), at: 0)
        return stored
    }

    func graph(_ query: MemoryGraphQuery) -> MemoryGraph {
        lock.withLock { () -> MemoryGraph in
            let includePrivate = query.effectiveIncludePrivate
            let records: [MemoryRecord] = memories.values
                .map(\.record)
                .filter { (record: MemoryRecord) -> Bool in Self.graphIncludes(record, query: query) && inLibrary(record.id, query.libraryID) }
                .sorted { (lhs: MemoryRecord, rhs: MemoryRecord) -> Bool in lhs.id < rhs.id }
            let nodes: [MemoryGraphNode] = records.map(Self.graphNode)
            let ids = Set(nodes.map(\.id))
            var counts: [String: Int] = [:]
            for node in nodes { if let scope = node.scope { counts[scope, default: 0] += 1 } }
            let groups = counts.keys.sorted().map { MemoryScopeGroup(scope: $0, title: FixtureCollabData.scopeTitles[$0], count: counts[$0]) }
            let shownLinks = links.filter { ids.contains($0.source) && ids.contains($0.target) }
            return MemoryGraph(nodes: nodes, groups: groups, links: shownLinks, total: nodes.count, truncated: false, includePrivate: includePrivate)
        }
    }

    private static func graphIncludes(_ record: MemoryRecord, query: MemoryGraphQuery) -> Bool {
        if record.archived { return false }
        if !query.effectiveIncludePrivate, record.visibility == .private { return false }
        if let scope = query.scope, record.scope != scope { return false }
        if let visibility = query.visibility, record.visibility != visibility { return false }
        let text = query.query.lowercased()
        if text.isEmpty { return true }
        if record.title.lowercased().contains(text) { return true }
        let tags: String = record.searchTags ?? ""
        return tags.lowercased().contains(text)
    }

    private static func graphNode(_ record: MemoryRecord) -> MemoryGraphNode {
        // 只有部分節點帶寫入者／工具／使用次數，用來測「有才顯示」。
        let provenance = FixtureCollabData.graphProvenance[record.id]
        return MemoryGraphNode(
            id: record.id, memoryKey: record.memoryKey, title: record.title, visibility: record.visibility,
            revision: record.revision, updatedAt: record.updatedAt, scope: record.scope,
            source: record.source, author: provenance?.author, tool: provenance?.tool, useCount: provenance?.uses,
            lastUsedAt: provenance.map { _ in record.updatedAt ?? .now }
        )
    }

    func link(_ request: MemoryLinkRequest) throws(HubAPIError) -> HubWriteResult {
        let result: Result<HubWriteResult, HubAPIError> = lock.withLock {
            guard memories[request.source] != nil, memories[request.target] != nil else { return .failure(.badRequest(serverMessage: "memory not found")) }
            let link = MemoryLink(source: request.source, target: request.target, relation: request.relation, createdAt: .now)
            if links.contains(where: { $0.id == link.id }) { return .failure(.conflict(serverMessage: "link exists")) }
            links.append(link)
            return .success(HubWriteResult())
        }
        return try result.get()
    }

    func unlink(_ request: MemoryLinkRequest) throws(HubAPIError) -> HubWriteResult {
        let result: Result<HubWriteResult, HubAPIError> = lock.withLock {
            let target = MemoryLink(source: request.source, target: request.target, relation: request.relation)
            guard let index = links.firstIndex(where: { $0.id == target.id }) else { return .failure(.conflict(serverMessage: "link not found")) }
            links.remove(at: index)
            return .success(HubWriteResult())
        }
        return try result.get()
    }

    // MARK: - 共用任務

    func taskList(_ query: TaskListQuery) -> CollaborationTaskList {
        lock.withLock { () -> CollaborationTaskList in
            let all: [CollaborationTask] = taskOrder.compactMap { (id: String) -> CollaborationTask? in tasks[id]?.task }
            let matched: [CollaborationTask] = all.filter { (task: CollaborationTask) -> Bool in Self.taskIncludes(task, query: query) }
            let page: [CollaborationTask] = Array(matched.dropFirst(query.offset).prefix(query.limit))
            let end: Int = query.offset + query.limit
            let next: Int? = end < matched.count ? end : nil
            return CollaborationTaskList(tasks: page, total: matched.count, nextOffset: next)
        }
    }

    private static func taskIncludes(_ task: CollaborationTask, query: TaskListQuery) -> Bool {
        if let status = query.status, task.status.rawValue != status { return false }
        let text = query.query.lowercased()
        if text.isEmpty { return true }
        if task.title.lowercased().contains(text) { return true }
        let summary: String = task.summary ?? ""
        return summary.lowercased().contains(text)
    }

    func taskDetail(id: String) throws(HubAPIError) -> CollaborationTaskDetail {
        let result: Result<CollaborationTaskDetail, HubAPIError> = lock.withLock {
            guard let stored = tasks[id] else { return .failure(.forbidden(serverMessage: "task not found")) }
            return .success(CollaborationTaskDetail(
                task: stored.task, checkpoint: stored.checkpoint, timeline: stored.timeline, handoffs: stored.handoffs,
                checkpointHistory: stored.checkpointHistory
            ))
        }
        return try result.get()
    }

    func requeue(_ request: TaskRequeueRequest) throws(HubAPIError) -> HubWriteResult {
        let result: Result<HubWriteResult, HubAPIError> = lock.withLock {
            guard var stored = tasks[request.taskID] else { return .failure(.forbidden(serverMessage: "task not found")) }
            guard stored.task.revision == request.expectedRevision else { return .failure(.conflict(serverMessage: "revision mismatch")) }
            guard stored.task.status.kind == .waiting else { return .failure(.conflict(serverMessage: "task is not waiting")) }
            let next = (stored.task.revision ?? 0) + 1
            stored.task.status = TaskStatus(rawValue: "pending")
            stored.task.owner = nil
            stored.task.revision = next
            stored.task.updatedAt = .now
            stored.timeline.insert(TaskTimelineEntry(id: "requeue-\(next)", at: .now, agent: "fixture.user@example.com", kind: "requeue", text: "重新開放給 AI 認領", status: TaskStatus(rawValue: "pending")), at: 0)
            tasks[request.taskID] = stored
            return .success(HubWriteResult(id: request.taskID, revision: next))
        }
        return try result.get()
    }
}

extension FixtureHubAPI: MemoryAPI, TaskCenterAPI {
    /// 依情境決定要不要失敗；跟 overview 一樣的規則。
    func gate() async throws(HubAPIError) {
        let elapsed = calls.elapsed()
        try? await Task.sleep(for: scenario == .slow ? .seconds(4) : .milliseconds(250))
        switch scenario {
        case .forbidden: throw .forbidden(serverMessage: nil)
        case .expired: throw .sessionExpired
        case .flaky where elapsed < 1.5: throw .server(status: 503)
        default: break
        }
    }

    private var isEmpty: Bool { scenario == .empty || scenario == .unconfigured }

    func memories(_ query: MemoryListQuery) async throws(HubAPIError) -> MemoryListResponse {
        try await gate()
        if isEmpty { return MemoryListResponse(memories: [], total: 0, nextOffset: nil, sources: []) }
        return collab.list(query)
    }

    func memory(id: String, revision: Int?) async throws(HubAPIError) -> MemoryDetail {
        try await gate()
        return try collab.detail(id: id, revision: revision)
    }

    func createMemory(_ request: MemoryCreate) async throws(HubAPIError) -> HubWriteResult {
        try? await Task.sleep(for: .milliseconds(400))
        return try collab.create(request)
    }

    func updateMemory(_ request: MemoryUpdate) async throws(HubAPIError) -> HubWriteResult {
        try? await Task.sleep(for: .milliseconds(400))
        return try collab.update(request)
    }

    func archiveMemory(_ request: MemoryArchiveRequest) async throws(HubAPIError) -> HubWriteResult {
        try? await Task.sleep(for: .milliseconds(400))
        return try collab.archive(request)
    }

    func restoreMemory(_ request: MemoryRestoreRequest) async throws(HubAPIError) -> HubWriteResult {
        try? await Task.sleep(for: .milliseconds(400))
        return try collab.restore(request)
    }

    func memoryGraph(_ query: MemoryGraphQuery) async throws(HubAPIError) -> MemoryGraph {
        try await gate()
        if isEmpty { return MemoryGraph(nodes: [], groups: [], links: [], total: 0, truncated: false, includePrivate: query.effectiveIncludePrivate) }
        return collab.graph(query)
    }

    func linkMemories(_ request: MemoryLinkRequest) async throws(HubAPIError) -> HubWriteResult {
        try? await Task.sleep(for: .milliseconds(300))
        return try collab.link(request)
    }

    func unlinkMemories(_ request: MemoryLinkRequest) async throws(HubAPIError) -> HubWriteResult {
        try? await Task.sleep(for: .milliseconds(300))
        return try collab.unlink(request)
    }

    func collaborationTasks(_ query: TaskListQuery) async throws(HubAPIError) -> CollaborationTaskList {
        try await gate()
        if isEmpty { return CollaborationTaskList(tasks: [], total: 0, nextOffset: nil) }
        return collab.taskList(query)
    }

    func taskDetail(id: String) async throws(HubAPIError) -> CollaborationTaskDetail {
        try await gate()
        return try collab.taskDetail(id: id)
    }

    func requeueTask(_ request: TaskRequeueRequest) async throws(HubAPIError) -> HubWriteResult {
        try? await Task.sleep(for: .milliseconds(400))
        return try collab.requeue(request)
    }
}

/// 虛構的記憶與任務（標題都標「虛構」）。
enum FixtureCollabData {
    struct MemorySeed {
        var record: MemoryRecord
        var versions: [MemoryVersion]
        var summaries: [MemoryVersionSummary]
    }

    struct TaskSeed {
        var task: CollaborationTask
        var checkpoint: TaskCheckpoint?
        var timeline: [TaskTimelineEntry]
        var handoffs: [TaskHandoff]
        /// nil＝伺服器沒給存檔歷史。
        var checkpointHistory: [TaskCheckpoint]? = nil
    }

    /// 記憶圖譜節點的寫入者、工具、使用次數（虛構）。
    static let graphProvenance: [String: (author: String, tool: String, uses: Int)] = [
        studyPlanID: ("claude", "save_memory", 12),
        handoffID: ("muse", "handoff_task", 4),
    ]

    static let scopeTitles: [String: String] = [
        "study": "學習",
        "health": "健康",
        "workflow": "工作流程",
        "notion": "Notion 匯入",
        "app": "App 新增",
    ]

    /// 固定 id，UI 測試和關聯用。
    static let studyPlanID = "00000000-0000-4000-8000-00000000a001"
    static let vocabID = "00000000-0000-4000-8000-00000000a002"
    static let essayID = "00000000-0000-4000-8000-00000000a003"
    static let sleepID = "00000000-0000-4000-8000-00000000a004"
    static let runID = "00000000-0000-4000-8000-00000000a005"
    static let handoffID = "00000000-0000-4000-8000-00000000a006"
    static let namingID = "00000000-0000-4000-8000-00000000a007"
    static let oldNamingID = "00000000-0000-4000-8000-00000000a008"
    static let notionHomeID = "00000000-0000-4000-8000-00000000a009"
    static let notionRulesID = "00000000-0000-4000-8000-00000000a010"
    static let diaryID = "00000000-0000-4000-8000-00000000a011"
    static let archivedID = "00000000-0000-4000-8000-00000000a012"

    static let links: [MemoryLink] = [
        MemoryLink(source: studyPlanID, target: vocabID, relation: .related),
        MemoryLink(source: essayID, target: studyPlanID, relation: .references),
        MemoryLink(source: runID, target: sleepID, relation: .related),
        MemoryLink(source: namingID, target: oldNamingID, relation: .supersedes),
        MemoryLink(source: handoffID, target: notionRulesID, relation: .continues),
        MemoryLink(source: notionHomeID, target: notionRulesID, relation: .references),
    ]

    static func memories(now: Date) -> [MemorySeed] {
        let hour: TimeInterval = 3600
        _ = FixtureEnvironment.fixtureMarker
        func seed(
            _ id: String, _ title: String, scope: String, visibility: MemoryVisibility, tags: String?, updated: TimeInterval,
            content: String, history: [(String, String, TimeInterval)] = [], source: MemorySource? = nil, archived: Bool = false
        ) -> MemorySeed {
            // history：較早的版本（內容、作者、幾小時前）。
            var versions: [MemoryVersion] = []
            var summaries: [MemoryVersionSummary] = []
            for (index, entry) in history.enumerated() {
                let at = now.addingTimeInterval(-entry.2 * hour)
                versions.append(MemoryVersion(revision: index + 1, title: title, content: entry.0, searchTags: tags, visibility: visibility, createdAt: at, actor: entry.1))
                summaries.insert(MemoryVersionSummary(revision: index + 1, createdAt: at, actor: entry.1, action: index == 0 ? "create" : "update"), at: 0)
            }
            let revision = history.count + 1
            let at = now.addingTimeInterval(-updated * hour)
            versions.append(MemoryVersion(revision: revision, title: title, content: content, searchTags: tags, visibility: visibility, createdAt: at, actor: "dot"))
            summaries.insert(MemoryVersionSummary(revision: revision, createdAt: at, actor: "dot", action: revision == 1 ? "create" : "update"), at: 0)
            let record = MemoryRecord(
                id: id, memoryKey: "fixture/\(scope)/\(revision)", title: title, content: content, searchTags: tags,
                visibility: visibility, scope: scope, revision: revision, updatedAt: at, archived: archived,
                archivedAt: archived ? at : nil, source: source
            )
            return MemorySeed(record: record, versions: versions, summaries: summaries)
        }
        let notion = { (title: String) in MemorySource(url: URL(string: "https://www.notion.so/fixture-page"), title: title, kind: "notion") }
        return [
            seed(studyPlanID, "虛構：週末讀書節奏", scope: "study", visibility: .personal, tags: "讀書, 週末, 計畫", updated: 2,
                 content: "## 週末讀書節奏（虛構）\n\n- 週六上午讀新章節\n- 週日下午**複習**整週筆記\n- [x] 先列出三個問題\n- [ ] 週日晚上檢查進度\n\n> 不要一次排太滿。",
                 history: [("週六上午讀新章節。", "chatgpt", 72), ("週六上午讀新章節，週日下午複習。", "claude", 30)]),
            seed(vocabID, "虛構：背單字用 3／5 輪", scope: "study", visibility: .shared, tags: "英文, 單字", updated: 20,
                 content: "每次背 3 個或 5 個字一輪，錯的字排進今天的複習。\n\n| 輪次 | 數量 |\n| --- | --- |\n| 第一輪 | 3 |\n| 第二輪 | 5 |",
                 history: [("每次背 5 個字。", "dot", 200)]),
            seed(essayID, "虛構：作文先寫大綱", scope: "study", visibility: .personal, tags: "作文", updated: 50,
                 content: "作文先寫三點大綱，再寫第一段。參考〈週末讀書節奏〉的時間安排。"),
            seed(sleepID, "虛構：晚上十一點前睡", scope: "health", visibility: .private, tags: "睡眠", updated: 8,
                 content: "目標：晚上十一點前睡。這是私人記憶，圖譜預設不顯示。"),
            seed(runID, "虛構：每週跑步兩次", scope: "health", visibility: .personal, tags: "運動", updated: 100,
                 content: "週二、週五傍晚各跑 30 分鐘。"),
            seed(handoffID, "虛構：換 AI 時先寫交接", scope: "workflow", visibility: .shared, tags: "交接, AI", updated: 5,
                 content: "換到另一個 AI 前，先寫：\n1. 做到哪裡\n2. 還沒做的\n3. 使用者的要求\n\n```\nsave_checkpoint → handoff_task\n```",
                 history: [("換 AI 前先寫做到哪裡。", "muse", 120)]),
            seed(namingID, "虛構：檔名用日期開頭", scope: "workflow", visibility: .personal, tags: "命名", updated: 26,
                 content: "檔名一律 `YYYY-MM-DD-主題`，取代舊的命名規則。"),
            seed(oldNamingID, "虛構：舊的命名規則", scope: "workflow", visibility: .personal, tags: "命名", updated: 400,
                 content: "檔名用主題開頭（已被新的規則取代）。"),
            seed(notionHomeID, "虛構：Notion 首頁整理方式", scope: "notion", visibility: .shared, tags: "Notion", updated: 60,
                 content: "從 Notion 匯入的虛構頁面。首頁只放三個連結。", source: notion("虛構：首頁整理")),
            seed(notionRulesID, "虛構：AI 記憶庫規則", scope: "notion", visibility: .personal, tags: "Notion, 規則", updated: 70,
                 content: "寫進記憶庫的每一筆都要標明是誰寫的。", source: notion("虛構：記憶庫規則")),
            seed(diaryID, "虛構：私人日記摘要", scope: "notion", visibility: .private, tags: "日記", updated: 12,
                 content: "私人內容（虛構）。", source: notion("虛構：日記")),
            seed(archivedID, "虛構：已封存的舊目標", scope: "study", visibility: .personal, tags: "目標", updated: 500,
                 content: "這筆已經封存（虛構）。", archived: true),
        ]
    }

    static func tasks(now: Date) -> [TaskSeed] {
        let hour: TimeInterval = 3600
        let calendar = Calendar.current
        let todayEvening = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: now) ?? now.addingTimeInterval(hour * 4)
        let task1Latest = TaskCheckpoint(
            category: "學習", summary: "已讀完第二章前半，整理出三個重點。",
            completedSteps: [TaskChecklistItem(text: "讀完第二章前半", agent: "dot", at: now.addingTimeInterval(-hour * 20)), TaskChecklistItem(text: "列出三個重點", agent: "claude", at: now.addingTimeInterval(-hour * 2))],
            decisions: [TaskDecision(text: "重點用條列，不用段落", reason: "使用者偏好簡短", agent: "claude", at: now.addingTimeInterval(-hour * 2))],
            resources: [TaskResource(title: "虛構參考書", url: URL(string: "https://example.com/book"), note: "第二章"), TaskResource(title: "圖書館借的紙本（沒有連結）")],
            nextSteps: [TaskChecklistItem(text: "補上第二章後半"), TaskChecklistItem(text: "排版成一頁")],
            submission: SubmissionStatus(raw: "not_submitted"), workspaceID: FixtureData.planID.uuidString,
            revision: 3, savedAt: now.addingTimeInterval(-hour), agent: "claude"
        )
        // 交接當時（dot 交給 claude 前）的存檔點，也是歷史裡的第 2 版。
        let task1AtHandoff = TaskCheckpoint(
            category: "學習", summary: "讀完第二章前半，後半還沒讀。",
            completedSteps: [TaskChecklistItem(text: "讀完第二章前半", agent: "dot", at: now.addingTimeInterval(-hour * 20))],
            resources: [TaskResource(title: "虛構參考書", url: URL(string: "https://example.com/book"), note: "第二章")],
            nextSteps: [TaskChecklistItem(text: "列出三個重點"), TaskChecklistItem(text: "補上第二章後半")],
            revision: 2, savedAt: now.addingTimeInterval(-hour * 3), agent: "dot"
        )
        let task1First = TaskCheckpoint(
            category: "學習", summary: "建立任務，先讀第二章。",
            nextSteps: [TaskChecklistItem(text: "讀完第二章前半"), TaskChecklistItem(text: "畫重點")],
            revision: 1, savedAt: now.addingTimeInterval(-hour * 29), agent: "dot"
        )
        return [
            TaskSeed(
                task: CollaborationTask(
                    id: "fx-task-1", title: "虛構任務：整理第二週讀書筆記", status: TaskStatus(rawValue: "in_progress"), revision: 4,
                    category: "學習", dueAt: todayEvening, summary: "把第二週的筆記整理成一頁。", request: "幫我把第二週的筆記整理成**一頁**重點，用繁體中文。",
                    owner: "claude", discoverer: "dot", progress: TaskProgress(completed: 2, total: 5),
                    submission: SubmissionStatus(raw: "not_submitted"), workspaceID: FixtureData.planID.uuidString,
                    createdAt: now.addingTimeInterval(-hour * 30), updatedAt: now.addingTimeInterval(-hour)
                ),
                checkpoint: task1Latest,
                timeline: [
                    TaskTimelineEntry(id: "t1-1", at: now.addingTimeInterval(-hour * 30), agent: "dot", kind: "create", text: "發現使用者需要整理筆記，建立任務"),
                    TaskTimelineEntry(id: "t1-2", at: now.addingTimeInterval(-hour * 20), agent: "dot", kind: "progress", text: "讀完第二章前半"),
                    TaskTimelineEntry(id: "t1-3", at: now.addingTimeInterval(-hour * 3), agent: "claude_code", kind: "claim", text: "認領任務", status: TaskStatus(rawValue: "in_progress"), revision: 3),
                    TaskTimelineEntry(id: "t1-4", at: now.addingTimeInterval(-hour * 2), agent: "claude_code", kind: "decision", text: "決定重點用條列", revision: 4, summary: "第二章重點改成條列", note: "決定重點用條列"),
                    TaskTimelineEntry(id: "t1-5", at: now.addingTimeInterval(-60 * 40), agent: "claude_code", kind: "update", text: "第二章重點改成條列", revision: 5, summary: "第二章重點改成條列"),
                    TaskTimelineEntry(id: "t1-6", at: now.addingTimeInterval(-60 * 3), agent: "claude_code", kind: "update", text: "第二章條列完成，開始第三章", revision: 6, summary: "第二章條列完成，開始第三章"),
                ],
                handoffs: [TaskHandoff(
                    id: "h1-1", from: "dot", to: "claude", at: now.addingTimeInterval(-hour * 3), note: "前半讀完了，後半交給你。", status: "accepted",
                    items: [
                        HandoffItem(kind: .file, text: "虛構：第二章前半筆記.md"),
                        HandoffItem(kind: .source, text: "虛構參考書", url: URL(string: "https://example.com/book")),
                        HandoffItem(kind: .fact, text: "使用者偏好條列重點"),
                        HandoffItem(kind: .step, text: "補上第二章後半"),
                        HandoffItem(kind: .file, text: "虛構：手寫筆記照片", lost: true, lostReason: "照片只在 dot 的對話裡，沒有上傳"),
                    ],
                    checkpoint: task1AtHandoff
                )],
                checkpointHistory: [task1Latest, task1AtHandoff, task1First]
            ),
            TaskSeed(
                task: CollaborationTask(
                    id: "fx-task-2", title: "虛構任務：查週末天氣", status: TaskStatus(rawValue: "pending"), revision: 1, category: "生活",
                    dueAt: now.addingTimeInterval(hour * 24 * 3), summary: "週六要出門，先查天氣。", discoverer: "muse",
                    createdAt: now.addingTimeInterval(-hour * 5), updatedAt: now.addingTimeInterval(-hour * 5)
                ),
                checkpoint: nil,
                timeline: [TaskTimelineEntry(id: "t2-1", at: now.addingTimeInterval(-hour * 5), agent: "muse", kind: "create", text: "建立任務")],
                handoffs: []
            ),
            TaskSeed(
                task: CollaborationTask(
                    id: "fx-task-3", title: "虛構任務：英文作文第一段", status: TaskStatus(rawValue: "awaiting_confirmation"), revision: 5, category: "學習",
                    dueAt: now.addingTimeInterval(hour * 24 * 5), summary: "第一段寫好了，等使用者確認。", request: "寫作文第一段，150 字內。",
                    owner: "codex", discoverer: "claude", progress: TaskProgress(fraction: 0.8),
                    handoff: TaskHandoffState(status: "pending", toAgent: "codex", fromAgent: "claude", count: 1, at: now.addingTimeInterval(-hour * 10)),
                    submission: SubmissionStatus(raw: "not_submitted"), workspaceID: FixtureData.essayID.uuidString,
                    createdAt: now.addingTimeInterval(-hour * 48), updatedAt: now.addingTimeInterval(-hour * 6)
                ),
                checkpoint: TaskCheckpoint(
                    summary: "第一段完成，等使用者確認用詞。",
                    completedSteps: [TaskChecklistItem(text: "寫大綱", agent: "claude"), TaskChecklistItem(text: "寫第一段", agent: "codex")],
                    nextSteps: [TaskChecklistItem(text: "等使用者確認")],
                    submission: SubmissionStatus(raw: "not_submitted")
                ),
                timeline: [
                    TaskTimelineEntry(id: "t3-1", at: now.addingTimeInterval(-hour * 48), agent: "claude", kind: "create", text: "建立任務"),
                    TaskTimelineEntry(id: "t3-2", at: now.addingTimeInterval(-hour * 6), agent: "codex", kind: "status", text: "第一段完成，等待確認", status: TaskStatus(rawValue: "awaiting_confirmation")),
                ],
                handoffs: [TaskHandoff(id: "h3-1", from: "claude", to: "codex", at: now.addingTimeInterval(-hour * 10), note: "大綱好了，請寫第一段。")]
            ),
            TaskSeed(
                task: CollaborationTask(
                    id: "fx-task-4", title: "虛構任務：數學作業第三題", status: TaskStatus(rawValue: "completed"), revision: 6, category: "作業",
                    dueAt: now.addingTimeInterval(-hour * 20), owner: "gemini", discoverer: "dot", progress: TaskProgress(completed: 3, total: 3),
                    submission: SubmissionStatus(raw: "not_submitted"), updatedAt: now.addingTimeInterval(-hour * 22)
                ),
                checkpoint: TaskCheckpoint(summary: "三題都算完了，但還沒上傳到學校系統。", completedSteps: [TaskChecklistItem(text: "算完三題")], submission: SubmissionStatus(raw: "not_submitted")),
                timeline: [TaskTimelineEntry(id: "t4-1", at: now.addingTimeInterval(-hour * 22), agent: "gemini", kind: "status", text: "成果完成", status: TaskStatus(rawValue: "completed"))],
                handoffs: []
            ),
            TaskSeed(
                task: CollaborationTask(
                    id: "fx-task-5", title: "虛構任務：社團報告投影片", status: TaskStatus(rawValue: "completed"), revision: 9, category: "作業",
                    owner: "claude", discoverer: "muse", progress: TaskProgress(completed: 4, total: 4),
                    submission: SubmissionStatus(raw: "submitted"), updatedAt: now.addingTimeInterval(-hour * 70)
                ),
                checkpoint: TaskCheckpoint(summary: "投影片完成並已繳交。", submission: SubmissionStatus(raw: "submitted")),
                timeline: [],
                handoffs: []
            ),
            TaskSeed(
                task: CollaborationTask(
                    id: "fx-task-6", title: "虛構任務：整理照片備份", status: TaskStatus(rawValue: "blocked"), revision: 2, category: "生活",
                    dueAt: now.addingTimeInterval(-hour * 26), summary: "等使用者提供雲端資料夾權限。", owner: "muse", discoverer: "muse",
                    handoff: TaskHandoffState(status: "pending", toAgent: "gemini", fromAgent: "muse", count: 1, at: now.addingTimeInterval(-hour * 29)),
                    updatedAt: now.addingTimeInterval(-hour * 29)
                ),
                checkpoint: nil,
                timeline: [TaskTimelineEntry(id: "t6-1", at: now.addingTimeInterval(-hour * 30), agent: "muse", kind: "status", text: "等使用者提供雲端資料夾權限", status: TaskStatus(rawValue: "blocked"))],
                handoffs: [TaskHandoff(id: "h6-1", from: "muse", to: "gemini", at: now.addingTimeInterval(-hour * 29), note: "拿到權限後請你接手分類。", status: "pending")]
            ),
        ]
    }
}
#endif
