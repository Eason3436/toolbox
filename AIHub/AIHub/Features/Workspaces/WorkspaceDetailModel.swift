import Foundation
import Observation
import HubKit

/// 單一工作區詳情的狀態。預設看最新版；選歷史版本只讀取、不改寫。
/// 切換版本或離開畫面時，SwiftUI 會取消舊的 `.task`，舊回應也不會蓋掉新畫面。
@MainActor
@Observable
final class WorkspaceDetailModel {
    let workspaceID: UUID
    /// nil＝最新版。
    var selectedRevision: Int?
    private(set) var state = Loadable<WorkspaceDetail>()
    /// 最新版的版本號（看歷史版本時用來顯示「回到最新」）。
    private(set) var latestRevision: Int?

    init(workspaceID: UUID) {
        self.workspaceID = workspaceID
    }

    func load(using hub: HubStore, force: Bool = false) async {
        let requested = selectedRevision
        if !force, let cached = hub.cachedDetail(id: workspaceID, revision: requested) {
            state.succeed(cached, at: state.fetchedAt ?? .now)
            remember(cached)
            // 歷史版本不會變，有快取就不用再問伺服器。
            if requested != nil { return }
        } else if let requested, state.value?.version?.revision != requested {
            // 換到沒讀過的歷史版本：先清掉畫面上其他版本的內容，以免看錯版。
            state.value = nil
            state.error = nil
        }
        state.isLoading = true
        do {
            let detail = try await hub.fetchDetail(id: workspaceID, revision: requested)
            guard !Task.isCancelled, requested == selectedRevision else { return }
            state.succeed(detail)
            remember(detail)
        } catch {
            guard requested == selectedRevision else { return }
            state.isLoading = false
            if error == .cancelled { return }
            state.fail(error)
        }
    }

    private func remember(_ detail: WorkspaceDetail) {
        if let latest = detail.latestRevision {
            latestRevision = max(latestRevision ?? latest, latest)
        }
    }

    /// 正在看的是歷史版本（不是最新）。
    var isViewingHistory: Bool {
        guard let shown = state.value?.version?.revision, let latest = latestRevision else { return false }
        return shown < latest
    }

    /// 比較時預設的兩個版本：目前這版和它的上一版。
    func defaultComparePair() -> (base: Int, target: Int)? {
        guard let detail = state.value, detail.versions.count >= 2 else { return nil }
        let target = detail.version?.revision ?? detail.versions[0].revision
        let base = detail.parentRevision(of: target)
            ?? detail.versions.first { $0.revision < target }?.revision
            ?? detail.versions[1].revision
        return base == target ? nil : (base, target)
    }
}
