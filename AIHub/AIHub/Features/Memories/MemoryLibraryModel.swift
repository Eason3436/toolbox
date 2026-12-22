import Foundation
import Observation
import HubKit

/// Library 和 Timeline 共用的記憶列表：搜尋、篩選、分頁載入（next_offset）。
/// 換了搜尋或篩選就清掉舊結果（不把別的條件的結果當成這次的）；只是寫入後重讀就保留舊列表直到新結果回來。
@MainActor
@Observable
final class MemoryLibraryModel {
    struct Filters: Hashable {
        var scope: String?
        var visibility: MemoryVisibility?
        var archived = false
        var libraryID: String?

        var isActive: Bool { scope != nil || visibility != nil || archived || libraryID != nil }
    }

    struct Key: Hashable {
        var query: String
        var filters: Filters
        var token: Int
    }

    var filters = Filters()
    /// 批次移動的多選模式。
    var isSelecting = false
    private(set) var items: [MemoryRecord] = []
    private(set) var total: Int?
    private(set) var nextOffset: Int?
    /// 伺服器回的分類清單；換條件時沿用上一次的（分類選單才不會忽隱忽現）。
    private(set) var sources: [MemoryScopeGroup] = []
    /// 記憶面板的分類標籤：沒有選分類時以伺服器清單為準，選了分類時只補新的（標籤列才不會縮成一個）。
    private(set) var knownSources: [MemoryScopeGroup] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    /// 第一頁讀取失敗。
    private(set) var error: HubAPIError?
    /// 下一頁讀取失敗（已有的列表照常顯示）。
    private(set) var pageError: HubAPIError?
    private(set) var fetchedAt: Date?
    private(set) var loadedKey: Key?
    /// 伺服器回了但看不懂、略過的筆數。
    private(set) var skippedCount = 0

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadedQuery: MemoryListQuery?

    static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func key(query: String, token: Int) -> Key {
        Key(query: Self.normalized(query), filters: filters, token: token)
    }

    /// 這個條件已經讀過、而且沒有錯誤。
    func isCurrent(_ key: Key) -> Bool {
        loadedKey == key && error == nil
    }

    /// 搜尋字改了（要等使用者停下來再送）。
    func needsDebounce(for key: Key) -> Bool {
        guard let loadedKey else { return false }
        return loadedKey.query != key.query
    }

    func load(store: MemoryStore, query text: String) async {
        let key = key(query: text, token: store.changeToken)
        generation += 1
        let mine = generation
        if loadedKey?.query != key.query || loadedKey?.filters != key.filters {
            // 不同條件：舊結果不能留著冒充新結果。
            items = []
            total = nil
            nextOffset = nil
            loadedKey = nil
        }
        isLoading = true
        error = nil
        pageError = nil
        let request = MemoryListQuery(
            query: key.query,
            archived: key.filters.archived,
            scope: key.filters.scope,
            visibility: key.filters.visibility,
            libraryID: key.filters.libraryID
        )
        do throws(HubAPIError) {
            let response = try await store.list(request)
            guard mine == generation else { return }
            items = Self.unique(response.memories)
            total = response.total
            nextOffset = Self.advancing(response.nextOffset, from: 0, received: response.memories.count)
            if !response.sources.isEmpty { sources = response.sources }
            if key.filters.scope == nil, key.filters.libraryID == nil, !key.filters.archived, !response.sources.isEmpty {
                knownSources = response.sources
            } else {
                for group in response.sources where !knownSources.contains(where: { $0.scope == group.scope }) {
                    knownSources.append(group)
                }
            }
            skippedCount = response.skippedItemCount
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

    func loadMore(store: MemoryStore) async {
        guard let offset = nextOffset, let query = loadedQuery, !isLoading, !isLoadingMore else { return }
        let mine = generation
        isLoadingMore = true
        pageError = nil
        do throws(HubAPIError) {
            let response = try await store.list(query.page(at: offset))
            guard mine == generation else { return }
            let known = Set(items.map(\.id))
            items.append(contentsOf: Self.unique(response.memories).filter { !known.contains($0.id) })
            total = response.total ?? total
            nextOffset = Self.advancing(response.nextOffset, from: offset, received: response.memories.count)
            skippedCount += response.skippedItemCount
            isLoadingMore = false
        } catch {
            guard mine == generation else { return }
            isLoadingMore = false
            if case .cancelled = error { return }
            pageError = error
        }
    }

    /// 下一頁的位置要往前進、而且這頁有資料，避免伺服器一直回同一個 offset 時無限讀取。
    static func advancing(_ next: Int?, from offset: Int, received: Int) -> Int? {
        guard let next, next > offset, received > 0 else { return nil }
        return next
    }

    static func unique(_ records: [MemoryRecord]) -> [MemoryRecord] {
        var seen = Set<String>()
        return records.filter { seen.insert($0.id).inserted }
    }

    func scopeTitle(_ scope: String?) -> String? {
        sources.title(for: scope)
    }

    /// 「共 N 筆」：伺服器有給總數就用總數，沒有就說已載入幾筆。
    var countText: String {
        if let total {
            return "共 \(total.formatted()) 筆"
        }
        return "已載入 \(items.count.formatted()) 筆"
    }

    func reset() {
        generation += 1
        items = []
        total = nil
        nextOffset = nil
        isLoading = false
        isLoadingMore = false
        error = nil
        pageError = nil
        loadedKey = nil
        loadedQuery = nil
    }
}
