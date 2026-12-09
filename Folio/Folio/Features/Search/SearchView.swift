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
    @State private var intent: SearchIntent?
    /// 使用者按了「只用關鍵字」：這一句不做時間／待辦的解讀
    @State private var literal = false

    var body: some View {
        List {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                Section {
                    SuggestionRow(text: "找有「期末考」的筆記", query: "期末考", set: $query)
                    SuggestionRow(text: "上週寫的筆記", query: "上週寫的筆記", set: $query)
                    SuggestionRow(text: "最近還有未完成待辦的頁面", query: "最近未完成待辦", set: $query)
                } header: {
                    Text("可以這樣找")
                } footer: {
                    scopeFooter
                }
            } else {
                if let intent, intent.hasFilters, !literal {
                    Section {
                        InterpretationRow(intent: intent) {
                            withAnimation(Motion.fade) { literal = true }
                        }
                    }
                }
                if hits.isEmpty, !searching, lastQuery == query {
                    ContentUnavailableView.search(text: query)
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(resolvedHits, id: \.hit.pageID) { item in
                            NavigationLink(value: Route.record(item.page)) {
                                SearchResultRow(hit: item.hit, page: item.page, terms: SearchText.terms(highlightTerms))
                            }
                        }
                    } footer: {
                        scopeFooter
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("搜尋")
        .searchable(text: $query, prompt: "搜尋標題、內文，或「上週的筆記」")
        .onChange(of: query) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespaces).isEmpty { literal = false }
        }
        .task(id: SearchKey(query: query, literal: literal)) {
            let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                hits = []
                intent = nil
                return
            }
            // 輸入時稍等一下再查，避免每打一個字就跑一次
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            searching = true
            let understood = literal ? SearchIntent(terms: text) : QueryInterpreter.interpret(text)
            let results = await run(understood, fullQuery: text)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.fade) {
                intent = understood
                hits = results
            }
            lastQuery = query
            searching = false
        }
    }

    private var highlightTerms: String {
        guard let intent, !literal else { return query }
        return intent.terms
    }

    /// 關鍵字交給全文索引；語意搜尋用整句（模型看得懂「上週」之外的意思）；時間、待辦條件在本機過濾
    private func run(_ intent: SearchIntent, fullQuery: String) async -> [SearchHit] {
        if intent.terms.isEmpty {
            // 只有條件、沒有關鍵字：列出那段時間改過的頁面
            return filteredPages(intent).map { page in
                SearchHit(pageID: page.notionID, title: page.title, path: "", snippet: nil,
                          lastEdited: page.lastEditedTime, score: 0, source: .keyword)
            }
        }
        let results = await search.search(intent.terms, semantic: fullQuery.count >= 2)
        guard intent.hasFilters else { return results }
        let allowed = Set(filteredPages(intent, among: results.map(\.pageID)).map(\.notionID))
        return results.filter { allowed.contains($0.pageID) }
    }

    private func filteredPages(_ intent: SearchIntent, among ids: [String]? = nil) -> [PageRecord] {
        var descriptor: FetchDescriptor<PageRecord>
        if let ids {
            descriptor = FetchDescriptor(predicate: #Predicate { ids.contains($0.notionID) })
        } else {
            descriptor = FetchDescriptor(predicate: #Predicate { $0.kindRaw == "page" },
                                         sortBy: [SortDescriptor(\.lastEditedTime, order: .reverse)])
        }
        let pages = (try? context.fetch(descriptor)) ?? []
        let matched = pages.filter { page in
            guard !page.isExcluded else { return false }
            if let range = intent.range, !range.contains(page.lastEditedTime) { return false }
            if intent.openTasksOnly, !(page.plainText ?? "").contains("[ ] ") { return false }
            return true
        }
        return ids == nil ? Array(matched.prefix(60)) : matched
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

private struct SearchKey: Hashable {
    var query: String
    var literal: Bool
}

/// 「理解為：上週 · 未完成待辦」：讓使用者看得出 App 怎麼解讀這句話，不對可以改回單純關鍵字
private struct InterpretationRow: View {
    let intent: SearchIntent
    var useKeywords: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "text.magnifyingglass")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("理解為").font(.caption).foregroundStyle(.secondary)
                Text(description).font(.subheadline.weight(.medium))
            }
            Spacer(minLength: 0)
            Button("只用關鍵字", action: useKeywords)
                .font(.subheadline)
                .buttonStyle(.borderless)
        }
    }

    private var description: String {
        var parts: [String] = []
        if let label = intent.rangeLabel { parts.append("\(label)改過") }
        if intent.openTasksOnly { parts.append("有未完成待辦") }
        if !intent.terms.isEmpty { parts.append("「\(intent.terms)」") }
        return parts.joined(separator: " · ")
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
