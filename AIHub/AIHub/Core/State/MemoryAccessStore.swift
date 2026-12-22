import Foundation
import Observation
import HubKit

/// 記憶庫與各 Agent 權限的資料存取。寫入後一律重新讀取，畫面以伺服器為準；不自動重送。
@MainActor
@Observable
final class MemoryAccessStore {
    private let api: any MemoryLibraryAPI
    @ObservationIgnored private let gate = WriteGate()
    @ObservationIgnored private var serial = 0

    private(set) var state = Loadable<MemoryAccessState>()
    /// 伺服器還沒有 `memory_access`：不顯示記憶庫選項，也不送 library_id（舊後端會忽略，變成假的篩選）。
    private(set) var isUnsupported = false
    private(set) var isWriting = false

    /// 記憶移動之後，記憶列表與圖譜要重讀。
    @ObservationIgnored var onMemoriesMoved: (@MainActor () -> Void)?
    @ObservationIgnored var onSessionExpired: (@MainActor () -> Void)? {
        didSet { gate.onSessionExpired = onSessionExpired }
    }

    init(api: any MemoryLibraryAPI) {
        self.api = api
    }

    var libraries: [MemoryLibrary] { state.value?.libraries ?? [] }

    func library(_ id: String?) -> MemoryLibrary? {
        state.value?.library(id: id)
    }

    // MARK: - 讀取

    func loadIfNeeded() async {
        guard state.value == nil, !state.isLoading, !isUnsupported else { return }
        await refresh()
    }

    /// 同時有好幾個讀取時只採用最後送出的那個，寫入前送出的舊結果不會蓋掉寫入後的。
    func refresh() async {
        serial += 1
        let mine = serial
        state.isLoading = true
        do throws(HubAPIError) {
            let value = try await api.memoryAccess()
            guard mine == serial else { return }
            state.succeed(value)
            isUnsupported = false
        } catch {
            guard mine == serial else { return }
            switch error {
            case .cancelled:
                state.isLoading = false
            case .badRequest, .endpointNotFound:
                // 舊版 ai-hub-ios 不認得這個 action。
                state.reset()
                isUnsupported = true
            default:
                state.fail(error)
                if error.requiresSignIn { onSessionExpired?() }
            }
        }
    }

    // MARK: - 寫入

    func create(_ request: MemoryLibraryCreate) async -> HubWriteOutcome {
        await write { api throws(HubAPIError) in try await api.createLibrary(request) }
    }

    func rename(_ request: MemoryLibraryRename) async -> HubWriteOutcome {
        await write { api throws(HubAPIError) in try await api.renameLibrary(request) }
    }

    func updateAccess(_ request: MemoryAccessUpdate) async -> HubWriteOutcome {
        await write { api throws(HubAPIError) in try await api.updateMemoryAccess(request) }
    }

    func activate(expectedRevision: Int) async -> HubWriteOutcome {
        await write { api throws(HubAPIError) in try await api.activateMemoryAccess(expectedRevision: expectedRevision) }
    }

    func move(_ request: MemoryMoveRequest) async -> HubWriteOutcome {
        let outcome = await write { api throws(HubAPIError) in try await api.moveMemories(request) }
        if outcome.needsReload { onMemoriesMoved?() }
        return outcome
    }

    private func write(
        _ send: @Sendable (any MemoryLibraryAPI) async throws(HubAPIError) -> HubWriteResult
    ) async -> HubWriteOutcome {
        guard let token = gate.begin() else { return WriteGate.busy }
        isWriting = true
        let result: Result<HubWriteResult, HubAPIError>
        do throws(HubAPIError) {
            result = .success(try await send(api))
        } catch {
            result = .failure(error)
        }
        let outcome = gate.finish(token, result)
        guard gate.isCurrent(token) else { return outcome }
        if outcome.needsReload { await refresh() }
        if gate.isCurrent(token) { isWriting = false }
        return outcome
    }

    /// 登出、換帳號時清空。
    func reset() {
        serial += 1
        gate.reset()
        state.reset()
        isUnsupported = false
        isWriting = false
    }
}
