import SwiftData
import SwiftUI

/// 搜尋：輸入就更新結果。同時用本機全文索引和系統語意搜尋，結果附內文摘錄、所在位置與修改時間。
/// 清楚標示搜尋範圍：只搜得到已同步到這台 iPhone 的內容。
struct SearchView: View {
    @Binding var query: String

    @Environment(SearchService.self) private var search
    @Environment(SyncEngine.self) private var sync
    @Environment(\.modelContext) private var context
    @State private var hits: [SearchHit] = []
    @State private var searching = false
    @State private var lastQuery = ""

    var body: some View {
        List {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                Section {
                    SuggestionRow(text: "找有「期末考」的筆記", query: "期末考", set: $query)
                    SuggestionRow(text: "找上課筆記裡的反駁技巧", query: "反駁", set: $query)
                } header: {
                    Text("可以這樣找")
                } footer: {
                    scopeFooter
                }
            } else if hits.isEmpty, !searching, lastQuery == query {
                ContentUnavailableView.search(text: query)
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(resolvedHits, id: \.hit.pageID) { item in
                        NavigationLink(value: Route.record(item.page)) {
                            SearchResultRow(hit: item.hit, page: item.page, terms: SearchText.terms(query))
                        }
                    }
                } footer: {
                    scopeFooter
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("搜尋")
        .searchable(text: $query, prompt: "搜尋標題、內文")
        .task(id: query) {
            let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                hits = []
                return
            }
            // 輸入時稍等一下再查，避免每打一個字就跑一次
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            searching = true
            let results = await search.search(text, semantic: text.count >= 2)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.fade) { hits = results }
            lastQuery = query
            searching = false
        }
    }

    /// 語意搜尋找到的只有 ID：從本機資料補標題、位置
    private var resolvedHits: [(hit: SearchHit, page: PageRecord)] {
        let ids = hits.map(\.pageID)
        let pages = (try? context.fetch(FetchDescriptor<PageRecord>(predicate: #Predicate { ids.contains($0.notionID) }))) ?? []
        let byID = Dictionary(uniqueKeysWithValues: pages.map { ($0.notionID, $0) })
        return hits.compactMap { hit in byID[hit.pageID].map { (hit, $0) } }
    }

    private var scopeFooter: some View {
        Group {
            if let last = sync.lastSyncedAt {
                Text("搜尋範圍：已同步到這台 iPhone 的 \(search.indexedCount) 個頁面，最後更新 \(last.formatted(.relative(presentation: .named)))。")
            } else {
                Text("搜尋範圍：這台 iPhone 上的 \(search.indexedCount) 個頁面。")
            }
        }
    }
}

private struct SuggestionRow: View {
    let text: String
    let query: String
    @Binding var set: String

    var body: some View {
        Button { set = query } label: {
            Label(text, systemImage: "magnifyingglass")
                .foregroundStyle(.primary)
        }
    }
}

private struct SearchResultRow: View {
    let hit: SearchHit
    let page: PageRecord
    let terms: [String]
    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                PageIcon(page: page, size: 16)
                Text(highlight(page.displayTitle)).font(.body.weight(.medium)).lineLimit(1)
            }
            if let snippet = hit.snippet ?? page.plainText.flatMap({ SearchText.snippet(in: $0, terms: terms) }) {
                Text(highlight(snippet))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 6) {
                let path = hit.path.isEmpty ? PageDirectory.path(of: page, context: context) : hit.path
                if !path.isEmpty { Text(path).lineLimit(1) }
                Text(page.lastEditedTime.formatted(.relative(presentation: .named)))
                if hit.source == .semantic {
                    Text("意思相近")
                }
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }

    private func highlight(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        for term in terms where !term.isEmpty {
            var start = attributed.startIndex
            while start < attributed.endIndex, let range = attributed[start...].range(of: term, options: .caseInsensitive) {
                attributed[range].foregroundColor = .accentColor
                attributed[range].inlinePresentationIntent = .stronglyEmphasized
                start = range.upperBound
            }
        }
        return attributed
    }
}
