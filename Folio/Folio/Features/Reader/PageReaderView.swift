import SwiftData
import SwiftUI
import UIKit

/// 筆記閱讀器：先顯示本機快取，背景檢查新版本。日期 → 標題 → 位置 → 摘要入口 → 正文
struct PageReaderView: View {
    let pageID: String

    @Environment(SyncEngine.self) private var sync
    @Environment(SearchService.self) private var search
    @Environment(\.modelContext) private var context
    @Query private var pages: [PageRecord]
    @Query private var blocks: [BlockRecord]
    @State private var tree: [NoteBlock] = []
    @State private var builtFor: String?

    init(pageID: String) {
        self.pageID = pageID
        let id = pageID
        _pages = Query(filter: #Predicate<PageRecord> { $0.notionID == id })
        _blocks = Query(filter: #Predicate<BlockRecord> { $0.pageID == id })
    }

    private var page: PageRecord? { pages.first }
    private var isLoading: Bool { sync.loadingPages.contains(pageID) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let page {
                    header(page)
                    IntelligenceSummaryView(page: page)
                        .padding(.top, 14)
                    Divider().padding(.vertical, 14)
                    content(page)
                } else if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else {
                    ContentUnavailableView("找不到這個頁面", systemImage: "doc.questionmark",
                                           description: Text(sync.pageErrors[pageID] ?? "可能已刪除，或沒有分享給整合。"))
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.bottom, 48)
            .readableColumn()
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .refreshable {
            sync.loadContent(pageID, force: true)
            await sync.waitForContent(pageID)
        }
        .task(id: "\(page?.contentHash ?? "")|\(page?.contentFetchedAt?.timeIntervalSince1970 ?? 0)") { await rebuildTree() }
        .task {
            page?.lastViewedAt = .now
            try? context.save()
            if !(page?.isSample ?? false) { sync.loadContent(pageID) }
        }
    }

    // MARK: - 頁首

    private func header(_ page: PageRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(page.lastEditedTime, format: .dateTime.year().month().day())
                .font(Typography.meta)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let emoji = page.iconEmoji { Text(emoji).font(.largeTitle) }
                Text(page.displayTitle)
                    .font(Typography.pageTitle)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
            }
            let path = PageDirectory.path(of: page, context: context)
            if !path.isEmpty {
                Text(path)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if page.isDatabaseRow {
                PropertyChips(values: PropertyValue.parse(page.properties))
                    .padding(.top, 4)
            }
        }
        .padding(.top, 8)
    }

    // MARK: - 正文

    @ViewBuilder
    private func content(_ page: PageRecord) -> some View {
        if !tree.isEmpty {
            BlockList(blocks: tree, depth: 0)
            if let error = sync.pageErrors[pageID] {
                StaleNotice(text: error)
            }
        } else if page.hasContent && blocks.isEmpty {
            Text("這頁沒有內容。")
                .foregroundStyle(.secondary)
        } else if isLoading || (builtFor == nil && !blocks.isEmpty) {
            PlaceholderLines()
        } else if let error = sync.pageErrors[pageID] {
            StaleNotice(text: error)
        } else if !sync.isConnected && !page.isSample {
            Text("還沒下載這頁的內容。連上 Notion 後打開就會下載。")
                .foregroundStyle(.secondary)
        }
    }

    /// 區塊樹在背景組好，捲動和返回手勢不會被卡住
    private func rebuildTree() async {
        let rows = blocks.map { BlockTree.Row(blockID: $0.blockID, parentBlockID: $0.parentBlockID, order: $0.order, raw: $0.raw) }
        let built = await Task.detached(priority: .userInitiated) { BlockTree.build(rows) }.value
        tree = built
        builtFor = page?.contentHash ?? ""
    }

    // MARK: - 工具列

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let page {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Favorites.toggle(page, context: context)
                } label: {
                    Image(systemName: page.isFavorite ? "star.fill" : "star")
                }
                .accessibilityLabel(page.isFavorite ? "取消收藏" : "加入收藏")
                .appFeedback(.selection, trigger: page.isFavorite)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let url = page.notionURL, !page.isSample {
                        Link(destination: url) { Label("在 Notion 開啟", systemImage: "arrow.up.forward.app") }
                        ShareLink(item: url) { Label("分享連結", systemImage: "square.and.arrow.up") }
                    }
                    Button {
                        UIPasteboard.general.string = page.plainText ?? ""
                    } label: {
                        Label("拷貝全文", systemImage: "doc.on.doc")
                    }
                    if sync.isConnected {
                        Button {
                            sync.loadContent(pageID, force: true)
                        } label: {
                            Label("重新下載", systemImage: "arrow.clockwise")
                        }
                    }
                    Divider()
                    Button {
                        page.isExcluded.toggle()
                        try? context.save()
                        Task { await sync.reindex([page]) }
                    } label: {
                        Label(page.isExcluded ? "納入 AI 與搜尋" : "排除在 AI 與搜尋之外",
                              systemImage: page.isExcluded ? "eye" : "eye.slash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("更多")
            }
        }
    }
}

/// 同步失敗時，在正文下方低調提示（內容仍是上次的快取）
private struct StaleNotice: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.top, 16)
    }
}

/// 載入中：幾條灰色線，不用轉圈擋住畫面
struct PlaceholderLines: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(0..<6, id: \.self) { index in
                RoundedRectangle(cornerRadius: 4)
                    .fill(.fill.tertiary)
                    .frame(height: 14)
                    .frame(maxWidth: index % 3 == 2 ? 220 : .infinity, alignment: .leading)
            }
        }
        .accessibilityLabel("正在載入")
    }
}
