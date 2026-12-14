import XCTest
import HubKit
@testable import AIHub

// 記憶管理、記憶圖譜、共用任務中心的 App 層狀態測試（不連網）。

// MARK: - 替身

/// 記憶 API 替身：照順序回傳預先排好的結果，記錄送出的請求。
actor StubMemoryAPI: MemoryAPI {
    var listResults: [Result<MemoryListResponse, HubAPIError>]
    var detailResults: [Result<MemoryDetail, HubAPIError>]
    var graphResults: [Result<MemoryGraph, HubAPIError>]
    var writeResults: [Result<HubWriteResult, HubAPIError>]
    private(set) var listQueries: [MemoryListQuery] = []
    private(set) var graphQueries: [MemoryGraphQuery] = []
    private(set) var writeActions: [String] = []
    private(set) var updates: [MemoryUpdate] = []

    private let delay: Duration

    init(
        list: [Result<MemoryListResponse, HubAPIError>] = [],
        detail: [Result<MemoryDetail, HubAPIError>] = [],
        graph: [Result<MemoryGraph, HubAPIError>] = [],
        writes: [Result<HubWriteResult, HubAPIError>] = [],
        delay: Duration = .zero
    ) {
        listResults = list
        detailResults = detail
        graphResults = graph
        writeResults = writes
        self.delay = delay
    }

    func memories(_ query: MemoryListQuery) async throws(HubAPIError) -> MemoryListResponse {
        listQueries.append(query)
        let result = listResults.isEmpty ? .failure(.server(status: 500)) : listResults.removeFirst()
        return try result.get()
    }

    func memory(id: String, revision: Int?) async throws(HubAPIError) -> MemoryDetail {
        let result = detailResults.isEmpty ? .failure(.server(status: 500)) : detailResults.removeFirst()
        return try result.get()
    }

    func memoryGraph(_ query: MemoryGraphQuery) async throws(HubAPIError) -> MemoryGraph {
        graphQueries.append(query)
        let result = graphResults.isEmpty ? .failure(.server(status: 500)) : graphResults.removeFirst()
        return try result.get()
    }

    private func write(_ action: String) throws(HubAPIError) -> HubWriteResult {
        writeActions.append(action)
        let result = writeResults.isEmpty ? .failure(.server(status: 500)) : writeResults.removeFirst()
        return try result.get()
    }

    func createMemory(_ request: MemoryCreate) async throws(HubAPIError) -> HubWriteResult { try write("create") }
    func updateMemory(_ request: MemoryUpdate) async throws(HubAPIError) -> HubWriteResult {
        updates.append(request)
        if delay > .zero { try? await Task.sleep(for: delay) }
        return try write("update")
    }
    func archiveMemory(_ request: MemoryArchiveRequest) async throws(HubAPIError) -> HubWriteResult { try write("archive") }
    func restoreMemory(_ request: MemoryRestoreRequest) async throws(HubAPIError) -> HubWriteResult { try write("restore") }
    func linkMemories(_ request: MemoryLinkRequest) async throws(HubAPIError) -> HubWriteResult { try write("link") }
    func unlinkMemories(_ request: MemoryLinkRequest) async throws(HubAPIError) -> HubWriteResult { try write("unlink") }
}

actor StubTaskAPI: TaskCenterAPI {
    var listResults: [Result<CollaborationTaskList, HubAPIError>]
    var requeueResults: [Result<HubWriteResult, HubAPIError>]
    private(set) var listQueries: [TaskListQuery] = []
    private(set) var requeues: [TaskRequeueRequest] = []

    init(list: [Result<CollaborationTaskList, HubAPIError>] = [], requeue: [Result<HubWriteResult, HubAPIError>] = []) {
        listResults = list
        requeueResults = requeue
    }

    func collaborationTasks(_ query: TaskListQuery) async throws(HubAPIError) -> CollaborationTaskList {
        listQueries.append(query)
        let result = listResults.isEmpty ? .failure(.server(status: 500)) : listResults.removeFirst()
        return try result.get()
    }

    func taskDetail(id: String) async throws(HubAPIError) -> CollaborationTaskDetail {
        throw .server(status: 500)
    }

    func requeueTask(_ request: TaskRequeueRequest) async throws(HubAPIError) -> HubWriteResult {
        requeues.append(request)
        let result = requeueResults.isEmpty ? .failure(.server(status: 500)) : requeueResults.removeFirst()
        return try result.get()
    }
}

enum CollabSample {
    static func memory(_ id: String, revision: Int? = 1, visibility: MemoryVisibility = .personal) -> MemoryRecord {
        MemoryRecord(id: id, title: "記憶 \(id)", content: "正文", visibility: visibility, scope: "study", revision: revision, updatedAt: .now)
    }

    static func list(_ ids: [String], total: Int?, next: Int?) -> MemoryListResponse {
        MemoryListResponse(memories: ids.map { memory($0) }, total: total, nextOffset: next, sources: [MemoryScopeGroup(scope: "study", title: "學習", count: total)])
    }

    static func graph(_ ids: [String], links: [MemoryLink] = []) -> MemoryGraph {
        MemoryGraph(
            nodes: ids.map { MemoryGraphNode(id: $0, title: "記憶 \($0)", visibility: .personal, scope: "study") },
            groups: [MemoryScopeGroup(scope: "study", title: "學習", count: ids.count)],
            links: links,
            total: ids.count,
            truncated: false,
            includePrivate: false
        )
    }
}

// MARK: - MemoryStore

@MainActor
final class MemoryStoreTests: XCTestCase {
    func testSavedWriteBumpsChangeToken() async {
        let api = StubMemoryAPI(writes: [.success(HubWriteResult(id: "m1", revision: 2))])
        let store = MemoryStore(api: api)
        let before = store.changeToken
        let outcome = await store.archive(MemoryArchiveRequest(memoryID: "m1", expectedRevision: 1, archived: true))
        XCTAssertEqual(outcome, .saved(HubWriteResult(id: "m1", revision: 2)))
        XCTAssertEqual(store.changeToken, before + 1, "成功後要重新讀取")
        XCTAssertFalse(store.isWriting)
    }

    func testConflictReloadsWithoutOverwriting() async {
        let api = StubMemoryAPI(writes: [.failure(.conflict(serverMessage: "revision mismatch"))])
        let store = MemoryStore(api: api)
        let before = store.changeToken
        let outcome = await store.restore(MemoryRestoreRequest(memoryID: "m1", expectedRevision: 3, revision: 1))
        guard case .conflict = outcome else { return XCTFail("409 要回報成衝突，實際：\(outcome)") }
        XCTAssertEqual(store.changeToken, before + 1, "409 要重新讀取最新版")
        let actions = await api.writeActions
        XCTAssertEqual(actions, ["restore"], "衝突不能自動重送")
    }

    func testDefiniteFailureDoesNotReload() async {
        let api = StubMemoryAPI(writes: [.failure(.badRequest(serverMessage: nil))])
        let store = MemoryStore(api: api)
        let before = store.changeToken
        let outcome = await store.link(MemoryLinkRequest(source: "a", target: "b", relation: .related))
        XCTAssertEqual(outcome, .failed(.badRequest(serverMessage: nil), uncertain: false))
        XCTAssertEqual(store.changeToken, before)
    }

    func testUncertainFailureReloadsAndIsNotRetried() async {
        let api = StubMemoryAPI(writes: [.failure(.timedOut), .success(HubWriteResult())])
        let store = MemoryStore(api: api)
        let before = store.changeToken
        let outcome = await store.create(MemoryCreate(requestKey: UUID().uuidString, fields: MemoryFields(title: "t", content: "c", searchTags: "", visibility: .personal)))
        XCTAssertEqual(outcome, .failed(.timedOut, uncertain: true))
        XCTAssertEqual(store.changeToken, before + 1, "結果不確定時要重新讀取")
        let actions = await api.writeActions
        XCTAssertEqual(actions.count, 1, "寫入不自動重送")
    }

    func testExpiredSessionHandsOffToSignIn() async {
        let api = StubMemoryAPI(writes: [.failure(.sessionExpired)])
        let store = MemoryStore(api: api)
        var expired = 0
        store.onSessionExpired = { expired += 1 }
        let outcome = await store.unlink(MemoryLinkRequest(source: "a", target: "b", relation: .related))
        XCTAssertEqual(outcome, .abandoned)
        XCTAssertEqual(expired, 1)
    }

    func testRelationGraphIsCachedUntilAWrite() async throws {
        let api = StubMemoryAPI(
            graph: [.success(CollabSample.graph(["a", "b"])), .success(CollabSample.graph(["a", "b", "c"]))],
            writes: [.success(HubWriteResult())]
        )
        let store = MemoryStore(api: api)
        let first = try await store.relationGraph()
        let second = try await store.relationGraph()
        XCTAssertEqual(first.nodes.count, 2)
        XCTAssertEqual(second.nodes.count, 2, "沒有寫入就用快取")
        var queries = await api.graphQueries
        XCTAssertEqual(queries.count, 1)
        XCTAssertTrue(queries[0].includePrivate, "詳情頁的關聯要看得到私人記憶")

        _ = await store.link(MemoryLinkRequest(source: "a", target: "c", relation: .references))
        let third = try await store.relationGraph()
        XCTAssertEqual(third.nodes.count, 3, "寫入後重讀")
        queries = await api.graphQueries
        XCTAssertEqual(queries.count, 2)
    }

    func testSignOutDuringWriteDropsTheLateResult() async throws {
        let api = StubMemoryAPI(writes: [.success(HubWriteResult(id: "m1", revision: 2))], delay: .milliseconds(300))
        let store = MemoryStore(api: api)
        let fields = MemoryFields(title: "t", content: "c", searchTags: "", visibility: .personal)
        let write = Task { await store.update(MemoryUpdate(memoryID: "m1", expectedRevision: 1, fields: fields, originalVisibility: .personal)) }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(store.isWriting)
        let second = await store.update(MemoryUpdate(memoryID: "m1", expectedRevision: 1, fields: fields, originalVisibility: .personal))
        XCTAssertEqual(second, WriteGate.busy, "同一時間只送一個")

        store.reset()
        let afterReset = store.changeToken
        let outcome = await write.value
        XCTAssertEqual(outcome, .abandoned, "登出後晚回來的結果不算數")
        XCTAssertEqual(store.changeToken, afterReset)
        XCTAssertFalse(store.isWriting)
    }
}

// MARK: - 列表（Library／Timeline）

@MainActor
final class MemoryLibraryModelTests: XCTestCase {
    func testLoadsFirstPageThenAppendsNextPageWithoutDuplicates() async {
        let api = StubMemoryAPI(list: [
            .success(CollabSample.list(["a", "b"], total: 3, next: 2)),
            .success(CollabSample.list(["b", "c"], total: 3, next: nil)),
        ])
        let store = MemoryStore(api: api)
        let model = MemoryLibraryModel()
        await model.load(store: store, query: "  讀書 ")
        XCTAssertEqual(model.items.map(\.id), ["a", "b"])
        XCTAssertEqual(model.nextOffset, 2)
        XCTAssertEqual(model.countText, "共 3 筆")
        XCTAssertEqual(model.scopeTitle("study"), "學習")

        await model.loadMore(store: store)
        XCTAssertEqual(model.items.map(\.id), ["a", "b", "c"], "重複的 id 不重複顯示")
        XCTAssertNil(model.nextOffset)

        let queries = await api.listQueries
        XCTAssertEqual(queries.map(\.offset), [0, 2])
        XCTAssertEqual(queries.first?.query, "讀書", "搜尋字去掉前後空白")
        XCTAssertEqual(queries.first?.limit, 30)
        XCTAssertEqual(queries.first?.archived, false)
    }

    func testStopsPagingWhenServerDoesNotAdvance() {
        XCTAssertNil(MemoryLibraryModel.advancing(30, from: 30, received: 30), "next_offset 沒有往前就停")
        XCTAssertNil(MemoryLibraryModel.advancing(60, from: 30, received: 0), "空的一頁就停")
        XCTAssertEqual(MemoryLibraryModel.advancing(60, from: 30, received: 30), 60)
    }

    func testChangingFiltersClearsOldResults() async {
        let api = StubMemoryAPI(list: [
            .success(CollabSample.list(["a"], total: 1, next: nil)),
            .failure(.offline),
        ])
        let store = MemoryStore(api: api)
        let model = MemoryLibraryModel()
        await model.load(store: store, query: "")
        XCTAssertEqual(model.items.count, 1)

        model.filters.archived = true
        await model.load(store: store, query: "")
        XCTAssertTrue(model.items.isEmpty, "換條件後讀取失敗，不能拿舊條件的結果冒充")
        XCTAssertEqual(model.error, .offline)
        let queries = await api.listQueries
        XCTAssertEqual(queries.last?.archived, true)
    }

    func testReloadAfterWriteKeepsListUntilNewResultArrives() async {
        let api = StubMemoryAPI(
            list: [.success(CollabSample.list(["a"], total: 1, next: nil)), .failure(.timedOut)],
            writes: [.success(HubWriteResult())]
        )
        let store = MemoryStore(api: api)
        let model = MemoryLibraryModel()
        await model.load(store: store, query: "")
        _ = await store.archive(MemoryArchiveRequest(memoryID: "a", expectedRevision: 1, archived: true))
        await model.load(store: store, query: "")
        XCTAssertEqual(model.items.map(\.id), ["a"], "同條件重讀失敗時保留舊列表")
        XCTAssertEqual(model.error, .timedOut)
    }
}

// MARK: - 圖譜

@MainActor
final class MemoryGraphModelTests: XCTestCase {
    func testLoadBuildsSceneAndKeepsPrivateHiddenByDefault() async {
        let link = MemoryLink(source: "a", target: "b", relation: .references)
        let api = StubMemoryAPI(graph: [.success(CollabSample.graph(["a", "b", "c"], links: [link]))])
        let store = MemoryStore(api: api)
        let model = MemoryGraphModel()
        model.reduceMotion = true
        model.viewSize = CGSize(width: 390, height: 600)
        await model.load(store: store, searchText: " 讀書 ")

        let queries = await api.graphQueries
        XCTAssertEqual(queries.first?.includePrivate, false, "預設隱藏私人記憶")
        XCTAssertEqual(queries.first?.query, "讀書")
        XCTAssertEqual(model.scene?.memoryIndex.count, 3)
        XCTAssertEqual(model.scene?.groups.count, 1, "一個分類中心")
        XCTAssertEqual(model.scene?.relationCount, 1)
        XCTAssertEqual(model.positions.count, model.scene?.nodes.count)
        XCTAssertEqual(model.scopeOptions.first?.value, "study")
    }

    func testSelectionFocusesNeighborsAndSurvivesReload() async {
        let link = MemoryLink(source: "a", target: "b", relation: .related)
        let api = StubMemoryAPI(graph: [
            .success(CollabSample.graph(["a", "b", "c"], links: [link])),
            .success(CollabSample.graph(["a", "b", "c", "d"], links: [link])),
        ])
        let store = MemoryStore(api: api)
        let model = MemoryGraphModel()
        model.reduceMotion = true
        await model.load(store: store, searchText: "")
        model.select(memoryID: "a")
        guard let scene = model.scene, let a = scene.memoryIndex["a"], let b = scene.memoryIndex["b"], let c = scene.memoryIndex["c"] else {
            return XCTFail("缺節點")
        }
        let focus = model.focusSet ?? []
        XCTAssertTrue(focus.contains(a))
        XCTAssertTrue(focus.contains(b), "有關聯的亮起來")
        XCTAssertFalse(focus.contains(c), "同分類但沒有關聯的不算相鄰")

        model.query.scope = nil
        await model.load(store: store, searchText: "")
        XCTAssertEqual(model.scene?.memoryIndex.count, 4)
        XCTAssertEqual(model.selectedIndex, model.scene?.memoryIndex["a"], "重新讀取後保留聚焦")
    }

    func testZoomKeepsAnchorPointFixed() {
        let model = MemoryGraphModel()
        model.viewSize = CGSize(width: 400, height: 800)
        let anchor = CGPoint(x: 100, y: 200)
        let before = model.toWorld(anchor)
        model.zoom(by: 2, around: anchor)
        let after = model.toWorld(anchor)
        XCTAssertEqual(before.x, after.x, accuracy: 0.0001)
        XCTAssertEqual(before.y, after.y, accuracy: 0.0001)
        XCTAssertEqual(model.scale, 2)
        model.zoom(by: 100)
        XCTAssertEqual(model.scale, MemoryGraphModel.maxScale, "縮放有上限")
    }
}

// MARK: - 任務中心

@MainActor
final class TaskCenterStateTests: XCTestCase {
    private func task(_ id: String, status: String, revision: Int? = 1, due: Date? = nil, owner: String? = nil, category: String? = nil) -> CollaborationTask {
        CollaborationTask(id: id, title: id, status: TaskStatus(rawValue: status), revision: revision, category: category, dueAt: due, owner: owner)
    }

    func testRequeueOutcomes() async {
        let api = StubTaskAPI(requeue: [.success(HubWriteResult(id: "t", revision: 6)), .failure(.conflict(serverMessage: nil))])
        let store = TaskCenterStore(api: api)
        let before = store.changeToken
        let ok = await store.requeue(TaskRequeueRequest(taskID: "t", expectedRevision: 5))
        XCTAssertEqual(ok, .saved(HubWriteResult(id: "t", revision: 6)))
        let conflict = await store.requeue(TaskRequeueRequest(taskID: "t", expectedRevision: 5))
        guard case .conflict = conflict else { return XCTFail("409 要回報成衝突") }
        XCTAssertEqual(store.changeToken, before + 2, "成功與衝突都要重新讀取最新版")
        let sent = await api.requeues
        XCTAssertEqual(sent.map(\.expectedRevision), [5, 5])
    }

    func testListPagingAndClientFilters() async {
        let now = Date.now
        let api = StubTaskAPI(list: [
            .success(CollaborationTaskList(tasks: [
                task("a", status: "pending", due: now.addingTimeInterval(3600), category: "學習"),
                task("b", status: "in_progress", owner: "claude", category: "作業"),
            ], total: 3, nextOffset: 2)),
            .success(CollaborationTaskList(tasks: [task("c", status: "awaiting_confirmation", owner: "codex")], total: 3, nextOffset: nil)),
        ])
        let store = TaskCenterStore(api: api)
        let model = TaskCenterModel()
        model.filters.status = "pending"
        await model.load(store: store, query: "")
        await model.loadMore(store: store)
        XCTAssertEqual(model.items.map(\.id), ["a", "b", "c"])
        let queries = await api.listQueries
        XCTAssertEqual(queries.first?.status, "pending", "狀態篩選送給伺服器")
        XCTAssertEqual(queries.map(\.offset), [0, 2])

        model.filters.category = "作業"
        XCTAssertEqual(model.filtered(now: now).map(\.id), ["b"])
        model.filters.category = nil
        model.filters.agent = "Codex"
        XCTAssertEqual(model.filtered(now: now).map(\.id), ["c"])
        model.filters.agent = nil
        model.filters.section = .waiting
        XCTAssertEqual(model.filtered(now: now).map(\.id), ["c"], "等待確認")
        model.filters.section = nil
        model.filters.due = .noDueDate
        XCTAssertEqual(model.filtered(now: now).map(\.id), ["b", "c"], "沒有期限")

        let counts = model.sectionCounts(now: now)
        XCTAssertEqual(counts[.unclaimed], 1)
        XCTAssertEqual(counts[.inProgress], 1)
        XCTAssertEqual(counts[.waiting], 1)
    }
}

// MARK: - 提示

final class HubNoticeTests: XCTestCase {
    @MainActor
    func testNoticeForOutcomes() {
        XCTAssertEqual(HubNotice.from(.saved(HubWriteResult()), success: "好了", successMessage: "m", subject: "記憶")?.tone, .success)
        XCTAssertEqual(HubNotice.from(.conflict(.conflict(serverMessage: nil)), success: "", successMessage: "", subject: "記憶")?.tone, .warning)
        XCTAssertEqual(HubNotice.from(.failed(.timedOut, uncertain: true), success: "", successMessage: "", subject: "記憶")?.title, "無法確定有沒有完成")
        XCTAssertEqual(HubNotice.from(.failed(.badRequest(serverMessage: nil), uncertain: false), success: "", successMessage: "", subject: "記憶")?.tone, .failure)
        XCTAssertNil(HubNotice.from(.abandoned, success: "", successMessage: "", subject: "記憶"))
    }

    @MainActor
    func testEditorBlocksEditingWithoutContentOrRevision() {
        let full = MemoryDetail(memory: CollabSample.memory("a"), version: nil, versions: [])
        XCTAssertNil(MemoryEditorView.editBlocker(for: full))
        var noContent = CollabSample.memory("b")
        noContent.content = nil
        XCTAssertNotNil(MemoryEditorView.editBlocker(for: MemoryDetail(memory: noContent, version: nil, versions: [])), "沒讀到正文不能編輯，免得蓋掉")
        XCTAssertNotNil(MemoryEditorView.editBlocker(for: MemoryDetail(memory: CollabSample.memory("c", revision: nil), version: nil, versions: [])))
    }
}
