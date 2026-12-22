#if DEBUG
import Foundation
import HubKit

/// 只在 DEBUG：虛構的記憶庫與權限後端。跟真的 API 一樣檢查版本（不符回 409）與可管理的 Agent。
// 可變狀態都在 lock 裡存取，所以可以標 @unchecked Sendable。
final class FixtureMemoryAccess: @unchecked Sendable {
    private let lock = NSLock()
    private var state: MemoryAccessState
    private var assignments: [String: String]
    private var createdKeys: [String: String] = [:]
    private var pendingConflict: Bool

    init(conflictOnFirstWrite: Bool) {
        pendingConflict = conflictOnFirstWrite
        let libraries: [MemoryLibrary] = [
            MemoryLibrary(id: "lib-private", kind: .private, name: "私人", revision: 1),
            MemoryLibrary(id: "lib-schoolwork", kind: .schoolwork, name: "課業", revision: 1),
            MemoryLibrary(id: "lib-development", kind: .development, name: "開發", revision: 1),
            MemoryLibrary(id: "lib-unclassified", kind: .unclassified, name: "未分類", revision: 1),
        ]
        let agents = FixtureData.managedAgents(now: .now).map { agent -> MemoryAccessAgent in
            let paused = agent.enabled == false
            let writes = agent.capabilities.contains("save_checkpoint")
            let ceiling: MemoryAccessLevel = paused ? .deny : (writes ? .write : .read)
            return MemoryAccessAgent(
                id: agent.id,
                manageable: agent.manageable,
                ceiling: ceiling,
                limits: paused ? ["disabled"] : (writes ? [] : ["profile"]),
                grants: agent.id == "muse" ? ["lib-schoolwork": .read] : [:]
            )
        }
        state = MemoryAccessState(isEnforced: false, revision: 1, libraries: libraries, agents: agents)
        assignments = [
            FixtureCollabData.studyPlanID: "lib-schoolwork",
            FixtureCollabData.vocabID: "lib-schoolwork",
            FixtureCollabData.diaryID: "lib-private",
            FixtureCollabData.namingID: "lib-development",
        ]
    }

    func library(of memoryID: String) -> String {
        lock.withLock { assignments[memoryID] ?? "lib-unclassified" }
    }

    func assign(_ memoryID: String, to libraryID: String) {
        lock.withLock { assignments[memoryID] = libraryID }
    }

    func snapshot(memoryIDs: [String]) -> MemoryAccessState {
        lock.withLock {
            var snapshot = state
            let counts = Dictionary(grouping: memoryIDs) { assignments[$0] ?? "lib-unclassified" }.mapValues(\.count)
            for index in snapshot.libraries.indices {
                snapshot.libraries[index].count = counts[snapshot.libraries[index].id] ?? 0
            }
            for index in snapshot.agents.indices where !snapshot.isEnforced {
                snapshot.agents[index].impact = Self.impact(snapshot.agents[index], counts: counts)
            }
            return snapshot
        }
    }

    private static func impact(_ agent: MemoryAccessAgent, counts: [String: Int]) -> MemoryAccessImpact {
        let total = counts.values.reduce(0, +)
        func allowed(_ level: MemoryAccessLevel) -> Int {
            counts.reduce(0) { sum, entry in agent.effective(agent.granted(entry.key)) >= level ? sum + entry.value : sum }
        }
        return MemoryAccessImpact(
            readableNow: agent.effective(.read) >= .read ? total : 0, readableAfter: allowed(.read),
            writableNow: agent.effective(.write) >= .write ? total : 0, writableAfter: allowed(.write)
        )
    }

    func create(_ request: MemoryLibraryCreate) -> Result<HubWriteResult, HubAPIError> {
        lock.withLock {
            if let existing = createdKeys[request.requestKey] { return .success(HubWriteResult(id: existing, revision: 1)) }
            if MemoryLibrary.nameIssue(request.name, existing: state.libraries) != nil {
                return .failure(.badRequest(serverMessage: "library name already exists"))
            }
            let id = "lib-\(createdKeys.count + 1)"
            createdKeys[request.requestKey] = id
            state.libraries.insert(MemoryLibrary(id: id, kind: .custom, name: request.name, revision: 1), at: state.libraries.count - 1)
            log("library_create", library: id, after: request.name)
            return .success(HubWriteResult(id: id, revision: 1))
        }
    }

    func rename(_ request: MemoryLibraryRename) -> Result<HubWriteResult, HubAPIError> {
        lock.withLock {
            guard let index = state.libraries.firstIndex(where: { $0.id == request.libraryID }) else {
                return .failure(.forbidden(serverMessage: "library not found"))
            }
            guard state.libraries[index].revision == request.expectedRevision else {
                return .failure(.conflict(serverMessage: "library revision mismatch"))
            }
            log("library_rename", library: request.libraryID, before: state.libraries[index].name, after: request.name)
            state.libraries[index].name = request.name
            state.libraries[index].revision = request.expectedRevision + 1
            return .success(HubWriteResult(id: request.libraryID, revision: request.expectedRevision + 1))
        }
    }

    func move(_ request: MemoryMoveRequest) -> Result<HubWriteResult, HubAPIError> {
        lock.withLock {
            guard request.expectedAccessRevision == state.revision else {
                return .failure(.conflict(serverMessage: "acl revision mismatch"))
            }
            for item in request.items where (assignments[item.memoryID] ?? "lib-unclassified") != item.expectedLibraryID {
                return .failure(.conflict(serverMessage: "memory library changed"))
            }
            for item in request.items {
                assignments[item.memoryID] = request.libraryID
                log("memory_move", library: request.libraryID, before: item.expectedLibraryID, after: request.libraryID)
            }
            return .success(HubWriteResult())
        }
    }

    func update(_ request: MemoryAccessUpdate) -> Result<HubWriteResult, HubAPIError> {
        lock.withLock {
            if pendingConflict {
                // 模擬另一台裝置剛好也改了權限。
                pendingConflict = false
                state.revision += 1
            }
            guard request.expectedRevision == state.revision else {
                return .failure(.conflict(serverMessage: "acl revision mismatch"))
            }
            for change in request.changes where state.agent(id: change.agentID)?.manageable != true {
                return .failure(.forbidden(serverMessage: "agent is not manageable"))
            }
            for change in request.changes {
                guard let index = state.agents.firstIndex(where: { $0.id == change.agentID }) else { continue }
                state.agents[index].grants[change.libraryID] = change.to
                log("access_change", agent: change.agentID, library: change.libraryID, before: change.from.rawValue, after: change.to.rawValue)
            }
            state.revision += 1
            return .success(HubWriteResult(revision: state.revision))
        }
    }

    func activate(expectedRevision: Int) -> Result<HubWriteResult, HubAPIError> {
        lock.withLock {
            guard expectedRevision == state.revision else {
                return .failure(.conflict(serverMessage: "acl revision mismatch"))
            }
            state.isEnforced = true
            state.revision += 1
            log("activate", before: "off", after: "enforce")
            return .success(HubWriteResult())
        }
    }

    private func log(_ action: String, agent: String? = nil, library: String? = nil, before: String? = nil, after: String? = nil) {
        state.audit.insert(
            MemoryAccessAuditEntry(id: "\(state.audit.count + 1)", at: .now, action: action, agentID: agent, libraryID: library, before: before, after: after),
            at: 0
        )
    }
}

extension FixtureHubAPI: MemoryLibraryAPI {
    private func backend() async throws(HubAPIError) -> FixtureMemoryAccess {
        try? await Task.sleep(for: .milliseconds(300))
        guard let access = collab.access else { throw .badRequest(serverMessage: "unknown action") }
        return access
    }

    func memoryAccess() async throws(HubAPIError) -> MemoryAccessState {
        try await gate()
        return try await backend().snapshot(memoryIDs: collab.activeIDs())
    }

    func createLibrary(_ request: MemoryLibraryCreate) async throws(HubAPIError) -> HubWriteResult {
        try await backend().create(request).get()
    }

    func renameLibrary(_ request: MemoryLibraryRename) async throws(HubAPIError) -> HubWriteResult {
        try await backend().rename(request).get()
    }

    func moveMemories(_ request: MemoryMoveRequest) async throws(HubAPIError) -> HubWriteResult {
        try await backend().move(request).get()
    }

    func updateMemoryAccess(_ request: MemoryAccessUpdate) async throws(HubAPIError) -> HubWriteResult {
        try await backend().update(request).get()
    }

    func activateMemoryAccess(expectedRevision: Int) async throws(HubAPIError) -> HubWriteResult {
        try await backend().activate(expectedRevision: expectedRevision).get()
    }
}
#endif
