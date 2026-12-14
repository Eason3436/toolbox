import SwiftUI
import HubKit

/// Library：搜尋結果與篩選後的記憶列表，捲到底自動讀下一頁。
struct MemoryLibraryView: View {
    let model: MemoryLibraryModel
    let searchText: String

    @Environment(MemoryStore.self) private var store

    var body: some View {
        List {
            MemoryListStatusSection(model: model, searchText: searchText)

            if !model.items.isEmpty {
                Section {
                    ForEach(model.items) { memory in
                        NavigationLink(value: MemoryRoute(id: memory.id, title: memory.displayTitle)) {
                            MemoryRow(memory: memory, scopeTitle: model.scopeTitle(memory.scope))
                        }
                        .onAppear {
                            if memory.id == model.items.last?.id {
                                Task { await model.loadMore(store: store) }
                            }
                        }
                    }
                } header: {
                    Text(model.countText)
                } footer: {
                    MemoryPageFooter(model: model)
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay { MemoryListOverlay(model: model, searchText: searchText) }
        .refreshable { await model.load(store: store, query: searchText) }
        .memoryListLoading(model: model, searchText: searchText)
        .hubAnimation(value: model.items.map(\.id))
        .accessibilityIdentifier("memoryLibrary")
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
            Text("已全部載入・\(HubTime.relative(fetchedAt))更新")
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
