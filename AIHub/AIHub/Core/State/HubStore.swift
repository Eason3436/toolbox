import Foundation
import Observation
import HubKit

/// 管理 API 的資料（只放記憶體）。一次 overview 供總覽、工作區、記憶、任務、設定共用。
/// 登出時 `reset()` 清空，換帳號不會看到上一個帳號的資料。
@MainActor
@Observable
final class HubStore {
    private(set) var overview = Loadable<OverviewResponse>()

    private let api: any HubAPI
    @ObservationIgnored private var overviewTask: Task<Void, Never>?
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
        detailCache.removeAll()
    }
}
