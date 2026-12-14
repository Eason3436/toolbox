import Foundation
import Observation
import HubKit

/// 協作動態：讀共用任務列表，再讀最近更新的幾個任務詳情，把時間軸與交接紀錄合成一條動態。
/// 只顯示伺服器記錄的事件。AI 之間的訊息要等通訊中心開放 API，這裡不推測。
@MainActor
@Observable
final class CollaborationStreamModel {
    /// 最多讀幾個任務的詳情（每個一次請求）。
    static let detailLimit = 12
    /// 同時讀幾個詳情。
    static let concurrency = 4

    var agentFilter: String?

    private(set) var events: [StreamEvent] = []
    /// 已載入的任務中、正在等使用者確認的。
    private(set) var waitingTasks: [CollaborationTask] = []
    /// 讀到詳情的任務數。
    private(set) var readTaskCount = 0
    /// 想讀但失敗的任務數（部分失敗時照樣顯示讀到的）。
    private(set) var failedTaskCount = 0
    private(set) var listedTaskCount = 0
    private(set) var total: Int?
    private(set) var isLoading = false
    private(set) var error: HubAPIError?
    /// 部分詳情讀取失敗時的第一個原因。
    private(set) var partialError: HubAPIError?
    private(set) var fetchedAt: Date?
    private(set) var loadedToken: Int?

    @ObservationIgnored private var generation = 0

    var agents: [String] { CollaborationStream.agents(in: events) }

    var visibleEvents: [StreamEvent] { CollaborationStream.filter(events, agent: agentFilter) }

    func isCurrent(token: Int) -> Bool {
        loadedToken == token && error == nil
    }

    func load(store: TaskCenterStore) async {
        generation += 1
        let mine = generation
        let token = store.changeToken
        isLoading = true
        error = nil
        do throws(HubAPIError) {
            let list = try await store.list(TaskListQuery())
            guard mine == generation else { return }
            let targets = CollaborationStream.recentTasks(list.tasks, limit: Self.detailLimit)
            let results = await Self.details(for: targets, store: store)
            guard mine == generation else { return }

            var details: [CollaborationTaskDetail] = []
            var failures: [HubAPIError] = []
            for result in results {
                switch result {
                case .success(let detail): details.append(detail)
                case .failure(let error): failures.append(error)
                }
            }
            if failures.contains(where: { if case .cancelled = $0 { return true } else { return false } }), details.isEmpty {
                isLoading = false
                return
            }
            // 全部失敗：當成讀取失敗（有舊資料時畫面顯示「上次讀到的」）。
            if details.isEmpty, let first = failures.first {
                isLoading = false
                error = first
                return
            }
            events = CollaborationStream.events(from: details)
            waitingTasks = TaskBoard.sorted(list.tasks.filter { $0.status.kind == .waiting })
            readTaskCount = details.count
            failedTaskCount = failures.count
            partialError = failures.first
            listedTaskCount = list.tasks.count
            total = list.total
            if let agentFilter, !agents.contains(agentFilter) {
                self.agentFilter = nil
            }
            fetchedAt = .now
            loadedToken = token
            isLoading = false
        } catch {
            guard mine == generation else { return }
            isLoading = false
            if case .cancelled = error { return }
            self.error = error
        }
    }

    /// 依 targets 的順序回傳結果；最多同時 `concurrency` 個請求。
    static func details(for tasks: [CollaborationTask], store: TaskCenterStore) async -> [Result<CollaborationTaskDetail, HubAPIError>] {
        guard !tasks.isEmpty else { return [] }
        let ids = tasks.map(\.id)
        var results = [Result<CollaborationTaskDetail, HubAPIError>?](repeating: nil, count: ids.count)
        await withTaskGroup(of: (Int, Result<CollaborationTaskDetail, HubAPIError>).self) { group in
            var next = 0
            while next < min(concurrency, ids.count) {
                let index = next
                let id = ids[index]
                group.addTask { (index, await CollaborationStreamModel.fetch(id, store: store)) }
                next += 1
            }
            while let finished = await group.next() {
                results[finished.0] = finished.1
                if next < ids.count {
                    let nextIndex = next
                    let id = ids[nextIndex]
                    group.addTask { (nextIndex, await CollaborationStreamModel.fetch(id, store: store)) }
                    next += 1
                }
            }
        }
        return results.compactMap { $0 }
    }

    private static func fetch(_ id: String, store: TaskCenterStore) async -> Result<CollaborationTaskDetail, HubAPIError> {
        do throws(HubAPIError) {
            return .success(try await store.detail(id: id))
        } catch {
            return .failure(error)
        }
    }

    /// 依日期分段（新的在前）；沒有時間的放最後一段。
    struct DaySection: Identifiable {
        var day: Date?
        var events: [StreamEvent]
        var id: String { day.map { "\($0.timeIntervalSinceReferenceDate)" } ?? "undated" }
    }

    static func sections(_ events: [StreamEvent], calendar: Calendar = .current) -> [DaySection] {
        var sections: [DaySection] = []
        var undated: [StreamEvent] = []
        for event in events {
            guard let at = event.at else {
                undated.append(event)
                continue
            }
            let day = calendar.startOfDay(for: at)
            if let last = sections.last, last.day == day {
                sections[sections.count - 1].events.append(event)
            } else {
                sections.append(DaySection(day: day, events: [event]))
            }
        }
        if !undated.isEmpty {
            sections.append(DaySection(day: nil, events: undated))
        }
        return sections
    }
}
