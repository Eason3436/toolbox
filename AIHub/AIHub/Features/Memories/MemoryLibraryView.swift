import SwiftUI
import HubKit

/// Library（記憶面板）：分類標籤＋依分類分組的列表，捲到底自動讀下一頁。
/// 每列有分享範圍、分類、版本、來源；往左滑封存或解除封存（先確認，經過 MemoryStore），往右滑看歷史版本（可還原）。
struct MemoryLibraryView: View {
    let model: MemoryLibraryModel
    let searchText: String

    @Environment(MemoryStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.openURL) private var openURL
    @Environment(MemoryAccessStore.self) private var access
    @State private var archiveTarget: ArchiveTarget?
    @State private var moveTarget: MemoryMoveTarget?
    @State private var selection: Set<String> = []
    @State private var notice: HubNotice?

    struct ArchiveTarget: Identifiable {
        let memory: MemoryRecord
        let archive: Bool
        var id: String { memory.id }
    }

    var body: some View {
        List(selection: model.isSelecting ? $selection : nil) {
            Section {
                MemoryScopeChips(model: model)
                    .selectionDisabled()
                    .listRowInsets(EdgeInsets(top: HubSpacing.xs, leading: 0, bottom: HubSpacing.xs, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            .listSectionSpacing(.compact)

            MemoryListStatusSection(model: model, searchText: searchText)

            if !model.items.isEmpty {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.memories) { memory in
                            row(memory)
                        }
                    } header: {
                        sectionHeader(section)
                    }
                }
                Section {
                    EmptyView()
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.countText)
                        MemoryPageFooter(model: model)
                        Text("往左滑可以封存或解除封存（不會永久刪除），往右滑看歷史版本或移動到其他記憶庫。")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay { MemoryListOverlay(model: model, searchText: searchText) }
        .refreshable { await model.load(store: store, query: searchText) }
        .memoryListLoading(model: model, searchText: searchText)
        .hubAnimation(value: model.items.map(\.id))
        .confirmationDialog(
            archiveTarget?.archive == true ? "封存這筆記憶？" : "解除封存？",
            isPresented: Binding(get: { archiveTarget != nil }, set: { if !$0 { archiveTarget = nil } }),
            titleVisibility: .visible,
            presenting: archiveTarget
        ) { target in
            Button(target.archive ? "封存" : "解除封存", role: target.archive ? ButtonRole.destructive : nil) {
                Task { await setArchived(target) }
            }
            .accessibilityIdentifier("confirmArchiveButton")
            Button("取消", role: .cancel) {}
        } message: { target in
            Text(target.archive
                 ? "「\(target.memory.displayTitle)」封存後不會出現在一般列表與圖譜，可以在「已封存」找到並解除封存。不會永久刪除。"
                 : "「\(target.memory.displayTitle)」會回到一般列表與圖譜。")
        }
        .environment(\.editMode, .constant(model.isSelecting ? .active : .inactive))
        .onChange(of: model.isSelecting) { selection = [] }
        // 識別碼要放在底部操作列之前，放在後面會蓋掉操作列按鈕自己的識別碼。
        .accessibilityIdentifier("memoryLibrary")
        .safeAreaBar(edge: .bottom) {
            if model.isSelecting {
                MemorySelectionBar(count: selectedMemories.count, cancel: { model.isSelecting = false }) {
                    moveTarget = MemoryMoveTarget(selectedMemories)
                }
            }
        }
        .sheet(item: $moveTarget) { target in
            MemoryMoveView(target: target) { outcome in
                if outcome.needsReload { model.isSelecting = false }
                notice = .from(
                    outcome,
                    success: "已移動 \(target.items.count.formatted()) 筆",
                    successMessage: "內容、版本與關聯都沒有改變。",
                    subject: "記憶"
                )
            }
        }
        .hubNotice($notice)
    }

    /// 只算目前列表上的：換了篩選之後，看不到的記憶不會被一起移動。
    private var selectedMemories: [MemoryRecord] {
        model.items.filter { selection.contains($0.id) }
    }

    /// 沒選分類時依分類分組（伺服器的分類順序）；選了分類就是一組。
    private var sections: [MemoryPanelSection] {
        if let scope = model.filters.scope {
            return [MemoryPanelSection(scope: scope, title: model.scopeTitle(scope) ?? scope, memories: model.items)]
        }
        return MemoryPanel.sections(model.items, groups: model.knownSources) { scope in
            model.knownSources.title(for: scope) ?? scope
        }
    }

    private func sectionHeader(_ section: MemoryPanelSection) -> some View {
        HStack(spacing: HubSpacing.xs) {
            Text(section.title)
            Spacer(minLength: 0)
            Group {
                if let total = section.serverCount, total != section.memories.count {
                    Text("已載入 \(section.memories.count.formatted())／共 \(total.formatted())")
                } else {
                    Text(section.memories.count.formatted())
                }
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ memory: MemoryRecord) -> some View {
        NavigationLink(value: MemoryRoute(id: memory.id, title: memory.displayTitle)) {
            MemoryRow(memory: memory, scopeTitle: model.filters.scope == nil ? nil : model.scopeTitle(memory.scope))
        }
        .onAppear {
            if memory.id == model.items.last?.id {
                Task { await model.loadMore(store: store) }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canArchive(memory) {
                if memory.archived {
                    Button("解除封存", systemImage: "tray.and.arrow.up") {
                        archiveTarget = ArchiveTarget(memory: memory, archive: false)
                    }
                    .tint(.green)
                } else {
                    Button("封存", systemImage: "archivebox") {
                        archiveTarget = ArchiveTarget(memory: memory, archive: true)
                    }
                    .tint(.orange)
                    .accessibilityIdentifier("swipeArchiveButton")
                }
            }
        }
        .swipeActions(edge: .leading) {
            Button("版本", systemImage: "clock.arrow.circlepath") {
                router.memoriesPath.append(MemoryVersionsRoute(memoryID: memory.id))
            }
            .tint(.indigo)
            if access.state.value != nil, let target = MemoryMoveTarget([memory]) {
                Button("移動", systemImage: "folder") { moveTarget = target }
                    .tint(.blue)
                    .accessibilityIdentifier("swipeMoveButton")
            }
        }
        .contextMenu {
            Button("歷史版本", systemImage: "clock.arrow.circlepath") {
                router.memoriesPath.append(MemoryVersionsRoute(memoryID: memory.id))
            }
            if access.state.value != nil, let target = MemoryMoveTarget([memory]) {
                Button("移動到其他記憶庫", systemImage: "folder") { moveTarget = target }
            }
            if let url = memory.source?.url {
                Button(memory.source?.isNotion == true ? "在 Notion 開啟" : "開啟原始來源", systemImage: "arrow.up.forward.square") {
                    openURL(url)
                }
            }
            if canArchive(memory) {
                Divider()
                if memory.archived {
                    Button("解除封存", systemImage: "tray.and.arrow.up") {
                        archiveTarget = ArchiveTarget(memory: memory, archive: false)
                    }
                } else {
                    Button("封存", systemImage: "archivebox", role: .destructive) {
                        archiveTarget = ArchiveTarget(memory: memory, archive: true)
                    }
                }
            }
        }
    }

    /// 跟詳情頁同一個規則：伺服器沒說不能改、而且有版本號（用來擋衝突）。
    private func canArchive(_ memory: MemoryRecord) -> Bool {
        memory.editable != false && memory.revision != nil && !store.isWriting
    }

    private func setArchived(_ target: ArchiveTarget) async {
        guard let revision = target.memory.revision else { return }
        let outcome = await store.archive(MemoryArchiveRequest(memoryID: target.memory.id, expectedRevision: revision, archived: target.archive))
        notice = HubNotice.from(
            outcome,
            success: target.archive ? "已封存" : "已解除封存",
            successMessage: target.archive ? "這筆記憶已移到「已封存」，可以隨時解除封存。" : "這筆記憶已回到一般列表與圖譜。",
            subject: "記憶"
        )
    }
}

/// 記憶面板上方的分類標籤：全部、各分類（伺服器有給數量就顯示）、已封存。
/// 點了就是伺服器端的分類篩選，跟左上角的篩選選單同一個條件。
private struct MemoryScopeChips: View {
    let model: MemoryLibraryModel

    var body: some View {
        let chips = MemoryPanel.chips(groups: model.knownSources, loaded: model.filters.scope == nil ? model.items : [])
        ScrollView(.horizontal) {
            HStack(spacing: HubSpacing.xs) {
                chip(title: "全部", count: nil, systemImage: "square.grid.2x2", selected: model.filters.scope == nil, identifier: "memoryScopeChip-all") {
                    model.filters.scope = nil
                }
                ForEach(chips) { group in
                    let selected = model.filters.scope == group.scope
                    chip(title: group.displayTitle, count: group.count, systemImage: nil, selected: selected, identifier: "memoryScopeChip-\(group.scope)") {
                        model.filters.scope = selected ? nil : group.scope
                    }
                }
                Divider()
                    .frame(height: 20)
                chip(title: "已封存", count: nil, systemImage: "archivebox", selected: model.filters.archived, identifier: "memoryArchivedChip") {
                    model.filters.archived.toggle()
                }
            }
            .padding(.horizontal, HubSpacing.m)
        }
        .scrollIndicators(.hidden)
        .sensoryFeedback(.selection, trigger: model.filters)
    }

    private func chip(title: String, count: Int?, systemImage: String?, selected: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .lineLimit(1)
                if let count {
                    Text(count.formatted())
                        .monospacedDigit()
                        .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, HubSpacing.s)
            .padding(.vertical, 6)
            .background(selected ? Color.accentColor : Color.hubCard, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { "\(title)，\($0) 筆" } ?? title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier(identifier)
    }
}

/// Timeline：依記憶列表的 updated_at 分天；展開一筆時才讀它的歷史版本（記憶詳情的 versions）。
/// 伺服器沒給時間的記憶另外列出，不替它們編時間。
struct MemoryTimelineView: View {
    let model: MemoryLibraryModel
    let searchText: String

    @Environment(MemoryStore.self) private var store
    @Environment(AppRouter.self) private var router
    @State private var expanded: Set<String> = []
    @State private var versions: [String: Loadable<MemoryDetail>] = [:]

    private var grouping: (days: [DayGrouping.Day<MemoryRecord>], undated: [MemoryRecord]) {
        DayGrouping.group(model.items, date: \.updatedAt, calendar: .current)
    }

    var body: some View {
        let grouping = grouping
        List {
            MemoryListStatusSection(model: model, searchText: searchText)

            ForEach(grouping.days, id: \.start) { day in
                Section {
                    ForEach(day.items) { memory in
                        timelineRows(memory)
                    }
                } header: {
                    Text(day.start.formatted(.dateTime.year().month().day().weekday(.abbreviated)))
                }
            }
            if !grouping.undated.isEmpty {
                Section {
                    ForEach(grouping.undated) { memory in
                        timelineRows(memory)
                    }
                } header: {
                    Text("沒有更新時間")
                } footer: {
                    Text("伺服器沒有提供這些記憶的更新時間，所以不放進日期裡。")
                }
            }
            if !model.items.isEmpty {
                Section {
                    EmptyView()
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("時間軸依「最後更新時間」排列；展開可以看到伺服器記錄的每個版本。沒有建立時間的版本不會補上時間。")
                        MemoryPageFooter(model: model)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay { MemoryListOverlay(model: model, searchText: searchText) }
        .refreshable { await model.load(store: store, query: searchText) }
        .memoryListLoading(model: model, searchText: searchText)
        .hubAnimation(value: expanded)
        .onChange(of: store.changeToken) {
            // 寫入之後版本變了：展開中的重新讀。
            versions = [:]
            for id in expanded {
                Task { await loadVersions(id) }
            }
        }
        .accessibilityIdentifier("memoryTimeline")
    }

    private func loadVersions(_ id: String) async {
        var state = versions[id] ?? Loadable()
        state.isLoading = true
        versions[id] = state
        do throws(HubAPIError) {
            let detail = try await store.detail(id: id)
            versions[id, default: Loadable()].succeed(detail)
        } catch {
            if case .cancelled = error {
                versions[id]?.isLoading = false
                return
            }
            versions[id, default: Loadable()].fail(error)
        }
    }

    @ViewBuilder
    private func timelineRows(_ memory: MemoryRecord) -> some View {
        TimelineMemoryRow(
            memory: memory,
            scopeTitle: model.scopeTitle(memory.scope),
            isExpanded: expanded.contains(memory.id),
            open: { router.memoriesPath.append(MemoryRoute(id: memory.id, title: memory.displayTitle)) },
            toggle: {
                if expanded.contains(memory.id) {
                    expanded.remove(memory.id)
                } else {
                    expanded.insert(memory.id)
                    if versions[memory.id]?.value == nil {
                        Task { await loadVersions(memory.id) }
                    }
                }
            }
        )
        .onAppear {
            if memory.id == model.items.last?.id {
                Task { await model.loadMore(store: store) }
            }
        }
        if expanded.contains(memory.id) {
            TimelineVersionRows(memoryID: memory.id, state: versions[memory.id] ?? Loadable()) {
                Task { await loadVersions(memory.id) }
            }
        }
    }
}

private struct TimelineMemoryRow: View {
    let memory: MemoryRecord
    let scopeTitle: String?
    let isExpanded: Bool
    let open: () -> Void
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: HubSpacing.s) {
            Button(action: open) {
                HStack(alignment: .top, spacing: HubSpacing.s) {
                    VStack(spacing: 0) {
                        Text(memory.updatedAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? "—")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(minWidth: 52, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(memory.displayTitle)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 6) {
                            MemoryVisibilityBadge(visibility: memory.visibility)
                            if let revision = memory.revision {
                                Text("第 \(revision) 版")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let scopeTitle {
                                Text(scopeTitle)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityHint("打開記憶詳情")

            Button(action: toggle) {
                Image(systemName: "clock.arrow.circlepath")
                    .symbolVariant(isExpanded ? .fill : .none)
                    .font(.body)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isExpanded ? "收起版本歷史" : "展開版本歷史")
            .accessibilityIdentifier("timelineVersionsToggle")
        }
    }
}

/// 展開後的版本列（資料由時間軸讀好傳進來；這裡不自己讀，避免每一列各讀一次）。
private struct TimelineVersionRows: View {
    let memoryID: String
    let state: Loadable<MemoryDetail>
    let retry: () -> Void

    var body: some View {
        switch state.phase {
        case .loading:
            HStack(spacing: HubSpacing.xs) {
                ProgressView()
                Text("正在讀取版本")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 64)
        case .failed(let error):
            HStack {
                Label(error.presentation.title, systemImage: error.presentation.systemImage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                if error.allowsManualRetry {
                    Button("重試", action: retry)
                        .buttonStyle(.borderless)
                        .font(.footnote)
                }
            }
            .padding(.leading, 64)
        case .loaded(let detail):
            if detail.versions.isEmpty {
                Text("伺服器沒有回傳歷史版本。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 64)
            } else {
                ForEach(detail.versions) { version in
                    NavigationLink(value: MemoryVersionRoute(memoryID: memoryID, revision: version.revision)) {
                        MemoryVersionLine(summary: version, isCurrent: version.revision == detail.currentRevision)
                    }
                    .padding(.leading, 64)
                }
            }
        }
    }
}

/// 列表最上面：讀取失敗但有舊資料、略過的筆數、篩選條件。
private struct MemoryListStatusSection: View {
    let model: MemoryLibraryModel
    let searchText: String
    @Environment(MemoryStore.self) private var store

    var body: some View {
        if (model.error != nil && !model.items.isEmpty) || model.skippedCount > 0 || model.filters.isActive {
            Section {
                if let error = model.error, !model.items.isEmpty {
                    HubStaleBanner(
                        title: error.presentation.title,
                        detail: "顯示的是上次讀到的列表。",
                        systemImage: error.presentation.systemImage
                    ) {
                        await model.load(store: store, query: searchText)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                if model.filters.isActive {
                    ActiveFilterLine(model: model)
                }
                if model.skippedCount > 0 {
                    Label("有 \(model.skippedCount) 筆資料格式看不懂，沒有顯示。", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .listSectionSpacing(.compact)
        }
    }
}

/// 目前套用的篩選（可以一鍵清除）。
private struct ActiveFilterLine: View {
    let model: MemoryLibraryModel
    @Environment(MemoryAccessStore.self) private var access

    var body: some View {
        HStack(spacing: HubSpacing.xs) {
            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(description)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button("清除") {
                model.filters = .init()
            }
            .font(.footnote)
            .buttonStyle(.borderless)
        }
    }

    private var description: String {
        var parts: [String] = []
        if let library = access.library(model.filters.libraryID) { parts.append(library.name) }
        if model.filters.archived { parts.append("已封存") }
        if let visibility = model.filters.visibility { parts.append(visibility.label) }
        if let scope = model.filters.scope { parts.append(model.scopeTitle(scope) ?? scope) }
        return "篩選：" + parts.joined(separator: "・")
    }
}

/// 列表底部：讀下一頁、下一頁失敗、全部讀完。
private struct MemoryPageFooter: View {
    let model: MemoryLibraryModel
    @Environment(MemoryStore.self) private var store

    var body: some View {
        if model.isLoadingMore {
            HStack(spacing: HubSpacing.xs) {
                ProgressView()
                Text("正在讀取更多")
            }
        } else if let error = model.pageError {
            HStack {
                Text("下一頁讀取失敗：\(error.presentation.title)")
                Spacer()
                Button("重試") { Task { await model.loadMore(store: store) } }
                    .buttonStyle(.borderless)
            }
        } else if model.nextOffset != nil {
            Button("讀取更多") { Task { await model.loadMore(store: store) } }
                .buttonStyle(.borderless)
        } else if let fetchedAt = model.fetchedAt {
            HubTimestampText(fetchedAt, prefix: "已全部載入・", suffix: "更新")
        }
    }
}

/// 沒有資料時：讀取中、錯誤、空結果。
private struct MemoryListOverlay: View {
    let model: MemoryLibraryModel
    let searchText: String
    @Environment(MemoryStore.self) private var store

    var body: some View {
        if model.items.isEmpty {
            if let error = model.error {
                HubErrorState(error: error) { await model.load(store: store, query: searchText) }
            } else if model.isLoading || model.loadedKey == nil {
                ProgressView("正在讀取記憶")
                    .accessibilityIdentifier("memoryListLoading")
            } else if !MemoryLibraryModel.normalized(searchText).isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else if model.filters.archived {
                HubEmptyState(title: "沒有已封存的記憶", systemImage: "archivebox", message: "封存的記憶會出現在這裡，可以解除封存。")
            } else if model.filters.isActive {
                HubEmptyState(title: "沒有符合的記憶", systemImage: "line.3.horizontal.decrease.circle", message: "換個分類或分享範圍試試。")
            } else {
                HubEmptyState(title: "還沒有記憶", systemImage: "brain", message: "按右上角的 ＋ 新增第一筆記憶。")
            }
        }
    }
}

extension View {
    /// 依搜尋字、篩選與寫入次數讀列表；只有搜尋字改了才等使用者停下來。
    func memoryListLoading(model: MemoryLibraryModel, searchText: String) -> some View {
        modifier(MemoryListLoading(model: model, searchText: searchText))
    }
}

private struct MemoryListLoading: ViewModifier {
    let model: MemoryLibraryModel
    let searchText: String
    @Environment(MemoryStore.self) private var store

    func body(content: Content) -> some View {
        let key = model.key(query: searchText, token: store.changeToken)
        content.task(id: key) {
            if model.isCurrent(key) { return }
            if model.needsDebounce(for: key) {
                try? await Task.sleep(for: .milliseconds(350))
                if Task.isCancelled { return }
            }
            await model.load(store: store, query: searchText)
        }
    }
}
