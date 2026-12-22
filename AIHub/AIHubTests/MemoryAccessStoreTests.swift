import XCTest
import HubKit
@testable import AIHub

/// 記憶庫權限 API 替身：照順序回傳排好的結果，記錄送出的寫入。
actor StubMemoryLibraryAPI: MemoryLibraryAPI {
    private var reads: [Result<MemoryAccessState, HubAPIError>]
    private var writes: [Result<HubWriteResult, HubAPIError>]
    private(set) var readCount = 0
    private(set) var actions: [String] = []

    init(reads: [Result<MemoryAccessState, HubAPIError>], writes: [Result<HubWriteResult, HubAPIError>] = []) {
        self.reads = reads
        self.writes = writes
    }

    func memoryAccess() async throws(HubAPIError) -> MemoryAccessState {
        readCount += 1
        let result = reads.isEmpty ? .failure(.server(status: 500)) : reads.removeFirst()
        return try result.get()
    }

    private func write(_ action: String) throws(HubAPIError) -> HubWriteResult {
        actions.append(action)
        let result = writes.isEmpty ? .failure(.server(status: 500)) : writes.removeFirst()
        return try result.get()
    }

    func createLibrary(_ request: MemoryLibraryCreate) async throws(HubAPIError) -> HubWriteResult { try write("create") }
    func renameLibrary(_ request: MemoryLibraryRename) async throws(HubAPIError) -> HubWriteResult { try write("rename") }
    func moveMemories(_ request: MemoryMoveRequest) async throws(HubAPIError) -> HubWriteResult { try write("move") }
    func updateMemoryAccess(_ request: MemoryAccessUpdate) async throws(HubAPIError) -> HubWriteResult { try write("access") }
    func activateMemoryAccess(expectedRevision: Int) async throws(HubAPIError) -> HubWriteResult { try write("activate") }
}

@MainActor
final class MemoryAccessStoreTests: XCTestCase {
    private func state(revision: Int) -> MemoryAccessState {
        MemoryAccessState(
            isEnforced: true, revision: revision,
            libraries: [MemoryLibrary(id: "d", kind: .development, name: "開發", revision: 1)],
            agents: [MemoryAccessAgent(id: "a", manageable: true, ceiling: .write)]
        )
    }

    private let update = MemoryAccessUpdate(
        expectedRevision: 1, changes: [MemoryAccessChange(agentID: "a", libraryID: "d", from: .deny, to: .read)]
    )
    private let move = MemoryMoveRequest(items: [.init(memoryID: "m", expectedLibraryID: "u")], libraryID: "d", expectedAccessRevision: 1)

    func testSavedChangeIsReadBack() async {
        let api = StubMemoryLibraryAPI(reads: [.success(state(revision: 1)), .success(state(revision: 2))], writes: [.success(HubWriteResult())])
        let store = MemoryAccessStore(api: api)
        await store.loadIfNeeded()
        await store.loadIfNeeded()
        let outcome = await store.updateAccess(update)
        XCTAssertEqual(outcome, .saved(HubWriteResult()))
        XCTAssertEqual(store.state.value?.revision, 2, "儲存後要顯示伺服器的新版本")
        let reads = await api.readCount
        XCTAssertEqual(reads, 2)
        XCTAssertFalse(store.isWriting)
    }

    func testConflictReloadsAndIsNotResent() async {
        let api = StubMemoryLibraryAPI(reads: [.success(state(revision: 5))], writes: [.failure(.conflict(serverMessage: nil)), .success(HubWriteResult())])
        let store = MemoryAccessStore(api: api)
        let outcome = await store.updateAccess(update)
        XCTAssertEqual(outcome, .conflict(.conflict(serverMessage: nil)))
        XCTAssertEqual(store.state.value?.revision, 5)
        let actions = await api.actions
        XCTAssertEqual(actions, ["access"])
    }

    func testOldBackendIsUnsupportedNotEmpty() async {
        let api = StubMemoryLibraryAPI(reads: [.failure(.badRequest(serverMessage: "unknown action")), .success(state(revision: 1))])
        let store = MemoryAccessStore(api: api)
        await store.loadIfNeeded()
        XCTAssertTrue(store.isUnsupported)
        XCTAssertNil(store.state.value)
        await store.refresh()
        XCTAssertFalse(store.isUnsupported, "後端更新後重新檢查就能用")
    }

    func testForbiddenIsAnErrorNotUnsupported() async {
        let store = MemoryAccessStore(api: StubMemoryLibraryAPI(reads: [.failure(.forbidden(serverMessage: nil))]))
        await store.refresh()
        XCTAssertFalse(store.isUnsupported)
        XCTAssertEqual(store.state.error, .forbidden(serverMessage: nil))
    }

    func testMoveReloadsMemoriesOnlyWhenTheServerMayHaveChanged() async {
        let api = StubMemoryLibraryAPI(
            reads: [.success(state(revision: 1)), .success(state(revision: 1))],
            writes: [.failure(.forbidden(serverMessage: nil)), .failure(.timedOut), .success(HubWriteResult())]
        )
        let store = MemoryAccessStore(api: api)
        var moved = 0
        store.onMemoriesMoved = { moved += 1 }
        _ = await store.move(move)
        XCTAssertEqual(moved, 0)
        let uncertain = await store.move(move)
        XCTAssertEqual(uncertain, .failed(.timedOut, uncertain: true))
        _ = await store.move(move)
        XCTAssertEqual(moved, 2)
    }

    func testSignOutClearsEverything() async {
        let store = MemoryAccessStore(api: StubMemoryLibraryAPI(reads: [.success(state(revision: 1))]))
        await store.refresh()
        store.reset()
        XCTAssertNil(store.state.value)
        XCTAssertTrue(store.libraries.isEmpty)
    }
}
