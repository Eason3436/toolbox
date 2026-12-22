import Foundation
import Observation
import HubKit

/// 記憶管理與記憶圖譜的資料存取（V3／V4）。列表、圖譜、詳情各自讀；
/// 任何寫入後 `changeToken` 加一，畫面看到就重新讀取（以伺服器為準，不在本機猜結果）。
@MainActor
@Observable
final class MemoryStore {
    private let api: any MemoryAPI
    @ObservationIgnored private let gate = WriteGate()
    @ObservationIgnored private var generation = 0
    /// 關聯清單用的圖譜（含私人記憶），寫入後作廢。
    @ObservationIgnored private var relationCache: (token: Int, graph: MemoryGraph)?
    @ObservationIgnored private var relationTask: (token: Int, task: Task<Result<MemoryGraph, HubAPIError>, Never>)?

    /// 寫入成功或結果不確定時加一。
    private(set) var changeToken = 0
    private(set) var isWriting = false
    /// 伺服器給過的分類名稱（列表的 sources、圖譜的 groups），詳情頁用來顯示「學習」而不是 study。
    private(set) var scopeTitles: [String: String] = [:]

    func scopeTitle(_ scope: String) -> String {
        scopeTitles[scope] ?? scope
    }

    private func remember(_ groups: [MemoryScopeGroup]) {
        for group in groups {
            guard let title = group.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { continue }
            if scopeTitles[group.scope] != title { scopeTitles[group.scope] = title }
        }
    }

    @ObservationIgnored var onSessionExpired: (@MainActor () -> Void)? {
        didSet { gate.onSessionExpired = onSessionExpired }
    }

    init(api: any MemoryAPI) {
        self.api = api
    }

    // MARK: - 讀取

    func list(_ query: MemoryListQuery) async throws(HubAPIError) -> MemoryListResponse {
        let started = generation
        do throws(HubAPIError) {
            let value = try await api.memories(query)
            guard started == generation else { throw HubAPIError.cancelled }
            remember(value.sources)
            return value
        } catch {
            throw handle(error)
        }
    }

    func detail(id: String, revision: Int? = nil) async throws(HubAPIError) -> MemoryDetail {
        let started = generation
        do throws(HubAPIError) {
            let value = try await api.memory(id: id, revision: revision)
            guard started == generation else { throw HubAPIError.cancelled }
            return value
        } catch {
            throw handle(error)
        }
    }

    func graph(_ query: MemoryGraphQuery) async throws(HubAPIError) -> MemoryGraph {
        let started = generation
        do throws(HubAPIError) {
            let value = try await api.memoryGraph(query)
            guard started == generation else { throw HubAPIError.cancelled }
            remember(value.groups)
            return value
        } catch {
            throw handle(error)
        }
    }

    /// 詳情頁的「關聯」：讀一次含私人記憶的完整圖譜，寫入後才重讀。
    func relationGraph() async throws(HubAPIError) -> MemoryGraph {
        let token = changeToken
        if let cache = relationCache, cache.token == token { return cache.graph }
        let task: Task<Result<MemoryGraph, HubAPIError>, Never>
        if let inFlight = relationTask, inFlight.token == token {
            task = inFlight.task
        } else {
            let api = self.api
            task = Task {
                do throws(HubAPIError) {
                    return .success(try await api.memoryGraph(MemoryGraphQuery(includePrivate: true)))
                } catch {
                    return .failure(error)
                }
            }
            relationTask = (token, task)
        }
        let started = generation
        let result = await task.value
        if relationTask?.token == token { relationTask = nil }
        guard started == generation else { throw HubAPIError.cancelled }
        switch result {
        case .success(let graph):
            relationCache = (token, graph)
            remember(graph.groups)
            return graph
        case .failure(let error):
            throw handle(error)
        }
    }

    // MARK: - 寫入

    func create(_ request: MemoryCreate) async -> HubWriteOutcome {
        guard let token = beginWrite() else { return WriteGate.busy }
        let result: Result<HubWriteResult, HubAPIError>
        do throws(HubAPIError) {
            result = .success(try await api.createMemory(request))
        } catch {
            result = .failure(error)
        }
        return finishWrite(token, result)
    }

    func update(_ request: MemoryUpdate) async -> HubWriteOutcome {
        guard let token = beginWrite() else { return WriteGate.busy }
        let result: Result<HubWriteResult, HubAPIError>
        do throws(HubAPIError) {
            result = .success(try await api.updateMemory(request))
        } catch {
            result = .failure(error)
        }
        return finishWrite(token, result)
    }

    func archive(_ request: MemoryArchiveRequest) async -> HubWriteOutcome {
        guard let token = beginWrite() else { return WriteGate.busy }
        let result: Result<HubWriteResult, HubAPIError>
        do throws(HubAPIError) {
            result = .success(try await api.archiveMemory(request))
        } catch {
            result = .failure(error)
        }
        return finishWrite(token, result)
    }

    func restore(_ request: MemoryRestoreRequest) async -> HubWriteOutcome {
        guard let token = beginWrite() else { return WriteGate.busy }
        let result: Result<HubWriteResult, HubAPIError>
        do throws(HubAPIError) {
            result = .success(try await api.restoreMemory(request))
        } catch {
            result = .failure(error)
        }
        return finishWrite(token, result)
    }

    func link(_ request: MemoryLinkRequest) async -> HubWriteOutcome {
        guard let token = beginWrite() else { return WriteGate.busy }
        let result: Result<HubWriteResult, HubAPIError>
        do throws(HubAPIError) {
            result = .success(try await api.linkMemories(request))
        } catch {
            result = .failure(error)
        }
        return finishWrite(token, result)
    }

    func unlink(_ request: MemoryLinkRequest) async -> HubWriteOutcome {
        guard let token = beginWrite() else { return WriteGate.busy }
        let result: Result<HubWriteResult, HubAPIError>
        do throws(HubAPIError) {
            result = .success(try await api.unlinkMemories(request))
        } catch {
            result = .failure(error)
        }
        return finishWrite(token, result)
    }

    private func beginWrite() -> Int? {
        guard let token = gate.begin() else { return nil }
        isWriting = true
        return token
    }

    private func finishWrite(_ token: Int, _ result: Result<HubWriteResult, HubAPIError>) -> HubWriteOutcome {
        let outcome = gate.finish(token, result)
        if gate.isCurrent(token) {
            isWriting = false
            if outcome.needsReload { changeToken += 1 }
        }
        return outcome
    }

    /// 記憶被移到別的記憶庫（`MemoryAccessStore` 寫入）：列表與圖譜重讀。
    func noteExternalChange() {
        changeToken += 1
    }

    // MARK: - 共用

    private func handle(_ error: HubAPIError) -> HubAPIError {
        if error.requiresSignIn { onSessionExpired?() }
        return error
    }

    /// 登出、換帳號時清空。
    func reset() {
        generation += 1
        gate.reset()
        isWriting = false
        relationCache = nil
        relationTask?.task.cancel()
        relationTask = nil
        scopeTitles = [:]
        changeToken += 1
    }
}

/// 共用任務中心的資料存取（V5）。
@MainActor
@Observable
final class TaskCenterStore {
    private let api: any TaskCenterAPI
    @ObservationIgnored private let gate = WriteGate()
    @ObservationIgnored private var generation = 0

    private(set) var changeToken = 0
    private(set) var isWriting = false

    @ObservationIgnored var onSessionExpired: (@MainActor () -> Void)? {
        didSet { gate.onSessionExpired = onSessionExpired }
    }

    init(api: any TaskCenterAPI) {
        self.api = api
    }

    func list(_ query: TaskListQuery) async throws(HubAPIError) -> CollaborationTaskList {
        let started = generation
        do throws(HubAPIError) {
            let value = try await api.collaborationTasks(query)
            guard started == generation else { throw HubAPIError.cancelled }
            return value
        } catch {
            if error.requiresSignIn { onSessionExpired?() }
            throw error
        }
    }

    func detail(id: String) async throws(HubAPIError) -> CollaborationTaskDetail {
        let started = generation
        do throws(HubAPIError) {
            let value = try await api.taskDetail(id: id)
            guard started == generation else { throw HubAPIError.cancelled }
            return value
        } catch {
            if error.requiresSignIn { onSessionExpired?() }
            throw error
        }
    }

    /// 把等待中的任務重新開放給 AI 認領。不自動重送；409 代表任務已經變了。
    func requeue(_ request: TaskRequeueRequest) async -> HubWriteOutcome {
        guard let token = gate.begin() else { return WriteGate.busy }
        isWriting = true
        let result: Result<HubWriteResult, HubAPIError>
        do throws(HubAPIError) {
            result = .success(try await api.requeueTask(request))
        } catch {
            result = .failure(error)
        }
        let outcome = gate.finish(token, result)
        if gate.isCurrent(token) {
            isWriting = false
            if outcome.needsReload { changeToken += 1 }
        }
        return outcome
    }

    func reset() {
        generation += 1
        gate.reset()
        isWriting = false
        changeToken += 1
    }
}
