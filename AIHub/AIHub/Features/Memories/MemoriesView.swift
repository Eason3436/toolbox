import SwiftUI
import HubKit

/// 記憶管理中心：頂部切換 Graph／Library／Timeline（預設 Graph），共用搜尋、新增與篩選。
/// 所有內容都從 ai-hub-ios 讀；寫入以伺服器回應為準，成功或結果不確定都重新讀取。
struct MemoriesView: View {
    @Environment(MemoryStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(MemoryAccessStore.self) private var access
    @State private var mode: MemoryBrowseMode = .graph
    @State private var searchText = ""
    @State private var library = MemoryLibraryModel()
    @State private var graph = MemoryGraphModel()
    @State private var showingCreate = false
    @State private var notice: HubNotice?

    var body: some View {
        content
            .background(Color.hubBackground)
            .navigationTitle("記憶")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: mode == .graph ? "搜尋圖譜" : "搜尋標題、正文與標籤")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("瀏覽方式", selection: $mode) {
                        ForEach(MemoryBrowseMode.allCases) { mode in
                            Text(mode.title)
                                .tag(mode)
                                .accessibilityLabel(mode.accessibilityName)
                        }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityIdentifier("memoryModePicker")
                }
                ToolbarItem(placement: .topBarLeading) {
                    filterMenu
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingCreate = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新增記憶")
                    .accessibilityIdentifier("newMemoryButton")
                }
            }
            .sheet(isPresented: $showingCreate) {
                MemoryEditorView(mode: .create, libraryID: mode == .graph ? graph.query.libraryID : library.filters.libraryID) { result, title in
                    notice = HubNotice(tone: .success, title: "已新增記憶", message: "伺服器已建立這筆記憶，列表與圖譜已重新讀取。")
                    if let id = result.id {
                        router.memoriesPath.append(MemoryRoute(id: id, title: title))
                    }
                }
            }
            .task { await access.loadIfNeeded() }
            .onChange(of: mode) { library.isSelecting = false }
            .hubNotice($notice)
            .sensoryFeedback(.selection, trigger: mode)
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .graph:
            MemoryGraphView(model: graph, searchText: searchText)
        case .library:
            MemoryLibraryView(model: library, searchText: searchText)
        case .timeline:
            MemoryTimelineView(model: library, searchText: searchText)
        }
    }

    // MARK: - 篩選

    @ViewBuilder
    private var filterMenu: some View {
        Menu {
            switch mode {
            case .graph:
                graphFilters
            case .library, .timeline:
                libraryFilters
            }
            Divider()
            if mode == .library, access.state.value != nil {
                Button("選取並移動", systemImage: "checkmark.circle") { library.isSelecting = true }
                    .accessibilityIdentifier("selectMemoriesButton")
            }
            Button("管理記憶庫與權限", systemImage: "books.vertical") {
                router.memoriesPath.append(MemoryAccessRoute.libraries)
            }
            .accessibilityIdentifier("manageLibrariesButton")
        } label: {
            Image(systemName: isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel(isFiltered ? "篩選（已套用）" : "篩選")
        .accessibilityIdentifier("memoryFilterMenu")
    }

    private var isFiltered: Bool {
        switch mode {
        case .graph: return graph.query.scope != nil || graph.query.visibility != nil || graph.query.libraryID != nil || graph.query.includePrivate
        case .library, .timeline: return library.filters.isActive
        }
    }

    /// 伺服器支援記憶庫才出現。
    @ViewBuilder
    private func libraryPicker(selection: Binding<String?>) -> some View {
        if !access.libraries.isEmpty {
            HubFilterPicker(
                title: "記憶庫",
                systemImage: "books.vertical",
                allLabel: "全部記憶庫",
                options: access.libraries.map { (value: $0.id, label: $0.name) },
                selection: selection
            )
        }
    }

    @ViewBuilder
    private var libraryFilters: some View {
        Picker(selection: $library.filters.archived) {
            Label("使用中", systemImage: "tray.full").tag(false)
            Label("已封存", systemImage: "archivebox").tag(true)
        } label: {
            Label("狀態", systemImage: "archivebox")
        }
        .pickerStyle(.menu)
        libraryPicker(selection: $library.filters.libraryID)
        HubFilterPicker(
            title: "分享範圍",
            systemImage: "person.2",
            allLabel: "全部範圍",
            options: [MemoryVisibility.shared, .personal, .private].map { (value: $0, label: $0.label) },
            selection: $library.filters.visibility
        )
        HubFilterPicker(
            title: "來源分類",
            systemImage: "folder",
            allLabel: "全部分類",
            options: library.sources.map { group in
                (value: group.scope, label: group.count.map { "\(group.displayTitle)（\($0)）" } ?? group.displayTitle)
            },
            selection: $library.filters.scope
        )
        if library.filters.isActive {
            Divider()
            Button("清除篩選", systemImage: "xmark.circle") {
                library.filters = .init()
            }
        }
    }

    @ViewBuilder
    private var graphFilters: some View {
        Toggle(isOn: $graph.query.includePrivate) {
            Label("顯示私人記憶", systemImage: "lock")
        }
        libraryPicker(selection: $graph.query.libraryID)
        HubFilterPicker(
            title: "分享範圍",
            systemImage: "person.2",
            allLabel: "全部範圍",
            options: [MemoryVisibility.shared, .personal, .private].map { (value: $0, label: $0.label) },
            selection: $graph.query.visibility
        )
        HubFilterPicker(
            title: "來源分類",
            systemImage: "folder",
            allLabel: "全部分類",
            options: graph.scopeOptions,
            selection: $graph.query.scope
        )
        if isFiltered {
            Divider()
            Button("清除篩選", systemImage: "xmark.circle") {
                graph.query = MemoryGraphQuery()
            }
        }
    }
}
