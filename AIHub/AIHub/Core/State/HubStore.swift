import Foundation
import Observation
import HubKit

/// 管理 API 的資料（只放記憶體）。一次 overview 供總覽、工作區、記憶、任務、設定共用；
/// Agent 管理另外讀 `agents`。登出時 `reset()` 清空，換帳號不會看到上一個帳號的資料。
@MainActor
@Observable
final class HubStore {
    private(set) var overview = Loadable<OverviewResponse>()
    private(set) var agents = Loadable<AgentsResponse>()
    /// 正在送出變更的 Agent（同一時間只送一個）。
    private(set) var savingAgentID: String?

    private let api: any HubAPI
    @ObservationIgnored private var overviewTask: Task<Void, Never>?
    @ObservationIgnored private var agentsTask: Task<Void, Never>?
    /// 每次 reset 加一：登出前發出的請求晚回來也不會寫進畫面。
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var detailCache: [DetailKey: WorkspaceDetail] = [:]
    /// 伺服器說登入失效時呼叫（由 AppEnvironment 接到 SessionStore）。
    @ObservationIgnored var onSessionExpired: (@MainActor () -> Void)?

    /// 超過這麼久沒更新，回到前景時自動更新。
    static let staleInterval: TimeInterval = 60

    private struct DetailKey: Hashable {
        var id: UUID
        var revision: Int?
    }

    init(api: any HubAPI) {
        self.api = api
    }

    // MARK: - Overview

    /// 第一次進入或資料過期時更新。
    /// 伺服器登記的顯示名稱（Agent Registry 不認得的 Agent 才用得到）。用完整 ID 比對，不猜。
    func registeredName(for id: String?) -> String? {
        guard let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        if let name = agents.value?.agents.first(where: { $0.id == id })?.displayName { return name }
        return overview.value?.agents.first(where: { $0.id == id })?.displayName
    }

    func refreshOverviewIfStale() async {
        if let fetchedAt = overview.fetchedAt, Date.now.timeIntervalSince(fetchedAt) < Self.staleInterval, overview.error == nil {
            return
        }
        await refreshOverview()
    }

    /// 手動或下拉更新。同時多個呼叫只送一個請求。
    func refreshOverview() async {
        if let inFlight = overviewTask {
            await inFlight.value
            return
        }
        let task = Task { await self.performOverviewRefresh() }
        overviewTask = task
        await task.value
        overviewTask = nil
    }

    private func performOverviewRefresh() async {
        let started = generation
        overview.isLoading = true
        do {
            let value = try await api.overview()
            guard started == generation else { return }
            overview.succeed(value)
        } catch {
            guard started == generation else { return }
            overview.isLoading = false
            handle(error) { overview.fail($0) }
        }
    }

    /// 設定頁：總覽和 Agent 管理同時讀。
    func refreshOverviewAndAgents() async {
        async let overview: Void = refreshOverview()
        async let agents: Void = refreshAgents()
        _ = await (overview, agents)
    }

    // MARK: - Agent 管理

    func refreshAgentsIfStale() async {
        if let fetchedAt = agents.fetchedAt, Date.now.timeIntervalSince(fetchedAt) < Self.staleInterval, agents.error == nil {
            return
        }
        await refreshAgents()
    }

    /// 讀取 Agent 管理資料。同時多個呼叫只送一個請求。
    /// `requireFresh`：寫入之後用，一定要拿到寫入完成之後才送出的請求（不能沿用寫入前就在跑的那個）。
    func refreshAgents(requireFresh: Bool = false) async {
        if let inFlight = agentsTask {
            await inFlight.value
            guard requireFresh else { return }
            if let newer = agentsTask, newer != inFlight {
                await newer.value
                return
            }
        }
        let task = Task { await self.performAgentsRefresh() }
        agentsTask = task
        await task.value
        if agentsTask == task { agentsTask = nil }
    }

    private func performAgentsRefresh() async {
        let started = generation
        agents.isLoading = true
        do {
            let value = try await api.agents()
            guard started == generation else { return }
            agents.succeed(value)
        } catch {
            guard started == generation else { return }
            agents.isLoading = false
            handle(error) { agents.fail($0) }
        }
    }

    enum AgentSaveOutcome: Equatable {
        /// 伺服器接受，已重新讀取最新設定。
        case saved
        /// 409：伺服器上的設定已經變了。沒有覆蓋，已重新讀取。
        case conflict(HubAPIError)
        /// 失敗。`uncertain`：可能已經套用（逾時、5xx…），已重新讀取讓使用者看實際狀態。
        case failed(HubAPIError, uncertain: Bool)
        /// 登出、登入逾期或請求被取消：畫面不用顯示什麼。
        case abandoned
    }

    /// 送出一個 Agent 的變更。成功或結果不確定時都重新讀取，不用本機的值猜伺服器狀態。
    func saveAgent(_ update: AgentUpdate) async -> AgentSaveOutcome {
        guard savingAgentID == nil else {
            return .failed(.invalidInput("上一個變更還在送出，請稍候。"), uncertain: false)
        }
        let maxDays = agents.value?.renewDaysRange.upperBound ?? AgentUpdate.renewDaysLimit.upperBound
        if let issue = update.validationIssue(maxRenewDays: maxDays) {
            return .failed(.invalidInput(issue), uncertain: false)
        }
        let started = generation
        savingAgentID = update.agentID
        defer { if started == generation { savingAgentID = nil } }

        do throws(HubAPIError) {
            _ = try await api.updateAgent(update)
            guard started == generation else { return .abandoned }
            await refreshAgents(requireFresh: true)
            // 總覽的 Agent 狀態也跟著變了，背景更新就好。
            Task { await self.refreshOverview() }
            return .saved
        } catch {
            guard started == generation else { return .abandoned }
            switch error {
            case .cancelled:
                return .abandoned
            case .sessionExpired, .notSignedIn:
                onSessionExpired?()
                return .abandoned
            case .conflict:
                await refreshAgents(requireFresh: true)
                return .conflict(error)
            default:
                let uncertain = error.writeOutcomeUncertain
                if uncertain {
                    await refreshAgents(requireFresh: true)
                }
                return .failed(error, uncertain: uncertain)
            }
        }
    }

    // MARK: - 工作區詳情

    /// 已經讀過的版本（歷史版本不會變，可以直接顯示）。
    func cachedDetail(id: UUID, revision: Int?) -> WorkspaceDetail? {
        detailCache[DetailKey(id: id, revision: revision)]
    }

    func fetchDetail(id: UUID, revision: Int?) async throws(HubAPIError) -> WorkspaceDetail {
        let started = generation
        do throws(HubAPIError) {
            let detail = try await api.workspace(id: id, revision: revision)
            guard started == generation else { throw HubAPIError.cancelled }
            detailCache[DetailKey(id: id, revision: revision)] = detail
            if let resolved = detail.version?.revision {
                detailCache[DetailKey(id: id, revision: resolved)] = detail
            }
            return detail
        } catch {
            if error.requiresSignIn { onSessionExpired?() }
            throw error
        }
    }

    // MARK: - 共用

    private func handle(_ error: HubAPIError, apply: (HubAPIError) -> Void) {
        switch error {
        case .cancelled:
            return
        case .sessionExpired, .notSignedIn:
            onSessionExpired?()
        default:
            apply(error)
        }
    }

    /// 登出、換帳號時清空所有資料與進行中的請求。
    func reset() {
        generation += 1
        overviewTask?.cancel()
        overviewTask = nil
        overview.reset()
        agentsTask?.cancel()
        agentsTask = nil
        agents.reset()
        savingAgentID = nil
        detailCache.removeAll()
    }
}
