import Foundation
import Observation
import HubKit

/// 共用任務列表：搜尋與狀態篩選送給伺服器（collaboration_tasks），
/// 分類、負責 Agent、期限在已載入的任務裡篩（畫面會註明是「已載入的」）。
@MainActor
@Observable
final class TaskCenterModel {
    enum DueFilter: String, CaseIterable, Identifiable {
        case overdue, today, week, noDueDate

        var id: String { rawValue }

        var label: String {
            switch self {
            case .overdue: return "已逾期"
            case .today: return "今天到期"
            case .week: return "7 天內到期"
            case .noDueDate: return "沒有期限"
            }
        }
    }

    struct Filters: Hashable {
        /// 伺服器的 status 原字串。
        var status: String?
        var category: String?
        var agent: String?
        var due: DueFilter?
        /// 總覽分區（今日、即將截止、待認領…）。
        var section: TaskCenterSection?

        var hasClientFilters: Bool { category != nil || agent != nil || due != nil }
        var isActive: Bool { status != nil || hasClientFilters || section != nil }
    }

    struct Key: Hashable {
        var query: String
        var status: String?
        var token: Int
    }

    var filters = Filters()
    private(set) var items: [CollaborationTask] = []
    private(set) var total: Int?
    private(set) var nextOffset: Int?
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var error: HubAPIError?
    private(set) var pageError: HubAPIError?
    private(set) var fetchedAt: Date?
    private(set) var loadedKey: Key?
    private(set) var skippedCount = 0
    /// 看過的狀態（狀態篩選選單用）。
    private(set) var knownStatuses: [TaskStatus] = []

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadedQuery: TaskListQuery?

    func key(query: String, token: Int) -> Key {
        Key(query: query.trimmingCharacters(in: .whitespacesAndNewlines), status: filters.status, token: token)
    }

    func isCurrent(_ key: Key) -> Bool {
        loadedKey == key && error == nil
    }

    func needsDebounce(for key: Key) -> Bool {
        guard let loadedKey else { return false }
        return loadedKey.query != key.query
    }

    func load(store: TaskCenterStore, query text: String) async {
        let key = key(query: text, token: store.changeToken)
        generation += 1
        let mine = generation
        if loadedKey?.query != key.query || loadedKey?.status != key.status {
            items = []
            total = nil
            nextOffset = nil
            loadedKey = nil
        }
        isLoading = true
        error = nil
        pageError = nil
        let request = TaskListQuery(query: key.query, status: key.status)
        do throws(HubAPIError) {
            let response = try await store.list(request)
            guard mine == generation else { return }
            items = Self.unique(response.tasks)
            total = response.total
            nextOffset = MemoryLibraryModel.advancing(response.nextOffset, from: 0, received: response.tasks.count)
            skippedCount = response.skippedItemCount
            remember(items.map(\.status))
            fetchedAt = .now
            loadedKey = key
            loadedQuery = request
            isLoading = false
        } catch {
            guard mine == generation else { return }
            isLoading = false
            if case .cancelled = error { return }
            self.error = error
        }
    }

    func loadMore(store: TaskCenterStore) async {
        guard let offset = nextOffset, let query = loadedQuery, !isLoading, !isLoadingMore else { return }
        let mine = generation
        isLoadingMore = true
        pageError = nil
        do throws(HubAPIError) {
            let response = try await store.list(query.page(at: offset))
            guard mine == generation else { return }
            let known = Set(items.map(\.id))
            let added = Self.unique(response.tasks).filter { !known.contains($0.id) }
            items.append(contentsOf: added)
            total = response.total ?? total
            nextOffset = MemoryLibraryModel.advancing(response.nextOffset, from: offset, received: response.tasks.count)
            skippedCount += response.skippedItemCount
            remember(added.map(\.status))
            isLoadingMore = false
        } catch {
            guard mine == generation else { return }
            isLoadingMore = false
            if case .cancelled = error { return }
            pageError = error
        }
    }

    private func remember(_ statuses: [TaskStatus]) {
        var set = Set(knownStatuses)
        set.formUnion(statuses)
        knownStatuses = set.sorted()
    }

    static func unique(_ tasks: [CollaborationTask]) -> [CollaborationTask] {
        var seen = Set<String>()
        return tasks.filter { seen.insert($0.id).inserted }
    }

    // MARK: - 本機篩選與分區

    func filtered(now: Date = .now, calendar: Calendar = .current) -> [CollaborationTask] {
        items.filter { task in
            if let category = filters.category, task.category != category { return false }
            if let agent = filters.agent, AgentIdentity(task.owner).displayName != agent { return false }
            if let due = filters.due, !Self.matches(task, due: due, now: now, calendar: calendar) { return false }
            if let section = filters.section, !TaskCenterSection.sections(for: task, now: now, calendar: calendar).contains(section) { return false }
            return true
        }
    }

    static func matches(_ task: CollaborationTask, due filter: DueFilter, now: Date, calendar: Calendar) -> Bool {
        guard let due = task.dueAt else { return filter == .noDueDate }
        let startOfToday = calendar.startOfDay(for: now)
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now
        let weekLimit = calendar.date(byAdding: .day, value: TaskCenterSection.dueSoonDays + 1, to: startOfToday) ?? now
        switch filter {
        case .overdue: return !task.isFinished && due < now
        case .today: return due >= startOfToday && due < startOfTomorrow
        case .week: return due >= startOfToday && due < weekLimit
        case .noDueDate: return false
        }
    }

    /// 已載入任務在各分區的數量。
    func sectionCounts(now: Date = .now, calendar: Calendar = .current) -> [TaskCenterSection: Int] {
        var counts: [TaskCenterSection: Int] = [:]
        for task in items {
            for section in TaskCenterSection.sections(for: task, now: now, calendar: calendar) {
                counts[section, default: 0] += 1
            }
        }
        return counts
    }

    var categories: [String] {
        Array(Set(items.compactMap(\.category))).sorted()
    }

    var agents: [String] {
        Array(Set(items.compactMap { $0.owner.map { AgentIdentity($0).displayName } })).sorted()
    }

    var countText: String {
        if let total { return "共 \(total.formatted()) 筆" }
        return "已載入 \(items.count.formatted()) 筆"
    }
}
