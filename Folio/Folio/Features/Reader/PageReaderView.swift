import SwiftData
import SwiftUI
import UIKit

/// 一頁筆記的外層：新頁面送到 Notion 後 ID 會換成正式的，這裡跟著換（編輯中先不換，鍵盤才不會收起來）
struct PageScreen: View {
    let routeID: String
    var startEditing = false

    @Environment(Outbox.self) private var outbox
    @State private var shownID: String?
    @State private var editing = false

    var body: some View {
        let id = shownID ?? routeID
        PageReaderView(pageID: id, editing: $editing)
            .id(id)
            .onAppear {
                guard shownID == nil else { return }
                shownID = outbox.resolve(routeID)
                if startEditing { editing = true }
            }
            .onChange(of: outbox.resolve(routeID)) { _, resolved in
                if !editing { shownID = resolved }
            }
            .onChange(of: editing) { _, isEditing in
                if !isEditing { shownID = outbox.resolve(routeID) }
            }
    }
}

/// 筆記閱讀器：先顯示本機快取，背景檢查新版本。日期 → 標題 → 位置 → 摘要卡片 → 正文。按「編輯」直接在原頁面改
struct PageReaderView: View {
    let pageID: String
    @Binding var editing: Bool

    @Environment(SyncEngine.self) private var sync
    @Environment(Outbox.self) private var outbox
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query private var pages: [PageRecord]
    @Query private var blocks: [BlockRecord]
    @State private var tree: [NoteBlock] = []
    @State private var builtFor: String?
    @State private var editor: EditorStore?
    @State private var titleText = ""
    @State private var editingProperties = false
    @State private var extractingTasks = false
    @State private var showsChanges = false
    @FocusState private var titleFocused: Bool

    init(pageID: String, editing: Binding<Bool>) {
        self.pageID = pageID
        _editing = editing
        let id = pageID
        _pages = Query(filter: #Predicate<PageRecord> { $0.notionID == id })
        _blocks = Query(filter: #Predicate<BlockRecord> { $0.pageID == id })
    }

    /// 編輯中暫時 ID 換成正式 ID 時，查詢還是舊的 ID：改用正式 ID 找
    private var page: PageRecord? {
        if let first = pages.first { return first }
        let resolved = outbox.resolve(pageID)
        guard resolved != pageID else { return nil }
        var descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.notionID == resolved })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private var isLoading: Bool { sync.loadingPages.contains(pageID) }
    private var canEdit: Bool { (page?.isSample ?? false) || sync.isConnected }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let page {
                    header(page)
                    if !editing {
                        IntelligenceSummaryView(page: page) { extractingTasks = true }
                            .padding(.top, 16)
                            .transition(.opacity)
                    }
                    Divider().padding(.vertical, 16)
                    content(page)
                } else if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else {
                    ContentUnavailableView("找不到這個頁面", systemImage: "doc.questionmark",
                                           description: Text(sync.pageErrors[pageID] ?? "可能已刪除，或沒有分享給整合。"))
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.bottom, editing ? 120 : 48)
            .readableColumn()
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) {
            if editing, let editor {
                VStack(spacing: 8) {
                    UndoDeleteBanner(store: editor)
                    EditorToolbar(store: editor)
                }
                .animation(Motion.snappy, value: editor.lastDeleted?.blockID)
            }
        }
        .environment(\.toggleTodo, editing ? nil : { id in toggleTodo(id) })
        .refreshable {
            guard !editing else { return }
            sync.loadContent(pageID, force: true)
            await sync.waitForContent(pageID)
        }
        .task(id: "\(page?.contentHash ?? "")|\(page?.contentFetchedAt?.timeIntervalSince1970 ?? 0)|\(blocks.count)") { await rebuildTree() }
        .task {
            page?.lastViewedAt = .now
            try? context.save()
            if !(page?.isSample ?? false), !editing { sync.loadContent(pageID) }
        }
        .onChange(of: editing, initial: true) { _, isEditing in
            if isEditing { startEditing() } else { finishEditing() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { editor?.commitDrafts() }
        }
        .onDisappear {
            if editing { finishEditing() }
        }
        .sheet(isPresented: $editingProperties) {
            if let page { PropertyEditorSheet(page: page) }
        }
        .sheet(isPresented: $extractingTasks) {
            if let page { TaskReviewSheet(page: page) }
        }
        .sheet(isPresented: $showsChanges) {
            NavigationStack { PendingChangesView(pageID: outbox.resolve(pageID)) }
        }
        .animation(Motion.fade, value: editing)
    }

    // MARK: - 頁首

    private func header(_ page: PageRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(page.lastEditedTime, format: .dateTime.year().month().day())
                .font(Typography.meta)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let emoji = page.iconEmoji { Text(emoji).font(.largeTitle) }
                if editing {
                    TextField("未命名", text: $titleText, axis: .vertical)
                        .font(Typography.pageTitle)
                        .focused($titleFocused)
                        .submitLabel(.next)
                        .onChange(of: titleText) { _, text in editor?.titleChanged(text) }
                        .onSubmit {
                            titleFocused = false
                            if editor?.rows.isEmpty ?? false { editor?.appendParagraph() }
                        }
                } else {
                    Text(page.displayTitle)
                        .font(Typography.pageTitle)
                        .textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            let path = PageDirectory.path(of: page, context: context)
            if !path.isEmpty {
                Text(path)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if page.isDatabaseRow {
                Button { editingProperties = true } label: {
                    HStack(spacing: 6) {
                        PropertyChips(values: PropertyValue.parse(page.properties))
                        Image(systemName: "chevron.forward")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                .accessibilityLabel("編輯屬性")
            }
            PendingChangesBadge(pageID: outbox.resolve(pageID)) { showsChanges = true }
                .padding(.top, 2)
        }
        .padding(.top, 8)
    }

    // MARK: - 正文

    @ViewBuilder
    private func content(_ page: PageRecord) -> some View {
        if editing, let editor {
            EditorView(store: editor)
        } else if !tree.isEmpty {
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

    // MARK: - 編輯

    private func startEditing() {
        guard let page, editor == nil else { return }
        sync.beginEditing(page.notionID)
        titleText = page.title
        let store = EditorStore(page: page, context: context, outbox: outbox, sync: sync)
        editor = store
        if page.title.isEmpty {
            titleFocused = true
        } else if store.rows.isEmpty {
            store.appendParagraph()
        }
    }

    private func finishEditing() {
        guard let editor else { return }
        editor.commitDrafts()
        titleFocused = false
        sync.endEditing(editor.pageID)
        self.editor = nil
    }

    private func toggleTodo(_ blockID: String) {
        guard let page else { return }
        EditorStore.toggleTodo(blockID: blockID, page: page, context: context, outbox: outbox, sync: sync)
    }

    // MARK: - 工具列

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let page {
            if editing {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { editing = false }
                        .fontWeight(.semibold)
                }
            } else {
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
                    Button { editing = true } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .disabled(!canEdit || page.kind != .page)
                    .accessibilityLabel("編輯")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    menu(page)
                }
            }
        }
    }

    private func menu(_ page: PageRecord) -> some View {
        Menu {
            if let url = page.notionURL, !page.isSample, !NotionID.isLocal(page.notionID) {
                Link(destination: url) { Label("在 Notion 開啟", systemImage: "arrow.up.forward.app") }
                ShareLink(item: url) { Label("分享連結", systemImage: "square.and.arrow.up") }
            }
            Button {
                UIPasteboard.general.string = page.plainText ?? ""
            } label: {
                Label("拷貝全文", systemImage: "doc.on.doc")
            }
            Button {
                extractingTasks = true
            } label: {
                Label("擷取待辦事項", systemImage: "checklist")
            }
            .disabled(page.isExcluded || !IntelligenceService.availability.isAvailable)
            if page.isDatabaseRow {
                Button {
                    editingProperties = true
                } label: {
                    Label("編輯屬性", systemImage: "slider.horizontal.3")
                }
            }
            if sync.isConnected, !outbox.hasChanges(page.notionID) {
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

extension EnvironmentValues {
    /// 閱讀模式下直接勾選待辦（編輯模式由編輯器處理）
    @Entry var toggleTodo: ((String) -> Void)? = nil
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
