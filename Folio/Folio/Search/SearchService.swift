import Foundation

/// 搜尋：本機全文索引（FTS5）＋系統語意搜尋（Core Spotlight），合併排序。
/// 只搜得到已同步到本機的內容；畫面會顯示索引範圍與更新時間。
@MainActor
@Observable
final class SearchService {
    let fts: FTSIndex
    private(set) var indexedCount = 0

    init(fts: FTSIndex = FTSIndex()) {
        self.fts = fts
    }

    func refreshCount() async {
        indexedCount = await fts.count()
    }

    /// spotlight：要放進系統搜尋的那部分（示範資料不放）
    func update(_ docs: [SearchDocument], spotlight: [SearchDocument]? = nil) async {
        guard !docs.isEmpty else { return }
        await fts.upsert(docs)
        await SpotlightIndex.index(spotlight ?? docs)
        await refreshCount()
    }

    func remove(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        await fts.remove(ids)
        await SpotlightIndex.remove(ids)
        await refreshCount()
    }

    func removeAll() async {
        await fts.destroy()
        await SpotlightIndex.removeAll()
        indexedCount = 0
    }

    /// 合併：兩邊都找到的最前面；只有語意找到的依它的排名放在後面
    func search(_ query: String, semantic: Bool) async -> [SearchHit] {
        async let keyword = fts.search(query)
        let semanticIDs = semantic ? await SpotlightIndex.semanticSearch(query) : []
        let hits = await keyword
        guard !semanticIDs.isEmpty else { return hits }
        return Self.merge(keyword: hits, semanticIDs: semanticIDs)
    }

    nonisolated static func merge(keyword: [SearchHit], semanticIDs: [String]) -> [SearchHit] {
        var byID: [String: SearchHit] = [:]
        for hit in keyword { byID[hit.pageID] = hit }
        for (rank, id) in semanticIDs.enumerated() {
            let bonus = max(1, 8 - Double(rank) * 0.3)
            if var hit = byID[id] {
                hit.score += bonus
                hit.source = .both
                byID[id] = hit
            } else {
                byID[id] = SearchHit(pageID: id, title: "", path: "", snippet: nil, lastEdited: .distantPast, score: bonus, source: .semantic)
            }
        }
        return byID.values.sorted { $0.score > $1.score }
    }
}
