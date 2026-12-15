import SwiftUI
import HubKit

/// 任務分頁：共用任務（Agent 收件匣：列表⇄看板）、Agent 看板、協作動態，以及原本的最近任務列表（overview）。
struct TaskCenterView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case shared, agents, stream, recent

        var id: String { rawValue }

        /// 分段控制上的短標題（iPhone 寬度放得下四段）。
        var title: String {
            switch self {
            case .shared: return "共用"
            case .agents: return "Agent"
            case .stream: return "動態"
            case .recent: return "最近"
            }
        }

        var accessibilityTitle: String {
            switch self {
            case .shared: return "共用任務"
            case .agents: return "Agent 看板"
            case .stream: return "協作動態"
            case .recent: return "最近任務"
            }
        }
    }

    @State private var mode: Mode = .shared
    /// 去過的分頁：留著不重建，捲動位置、展開狀態、已讀到的資料都保留；切換只換顯示。
    @State private var visited: Set<Mode> = [.shared]
    /// 共用任務的列表狀態；Agent 看板點「看任務」時直接套用 Agent 篩選。
    @State private var sharedModel = TaskCenterModel()

    // 分頁列原本放在導覽列的 principal：共用頁右邊有兩個按鈕＋搜尋時系統把它擠到左邊，其他頁沒有按鈕就置中，
    // 所以切換時會跳位置，子頁面各自的 toolbar／searchable 也讓導覽列每次重建。
    // 現在分頁列是自己的固定列（safeAreaBar，固定靠 leading、固定寬高），不在導覽列裡；
    // 各頁的按鈕放在導覽列 trailing，只有顯示中的那頁會放（isActive），不影響分頁列位置。
    var body: some View {
        ZStack {
            ForEach(Mode.allCases) { item in
                if visited.contains(item) {
                    page(item)
                        .opacity(mode == item ? 1 : 0)
                        .allowsHitTesting(mode == item)
                        .accessibilityHidden(mode != item)
                        .zIndex(mode == item ? 1 : 0)
                }
            }
        }
        .safeAreaBar(edge: .top) {
            TaskModeBar(selection: $mode)
        }
        .navigationTitle("任務")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: mode) { _, newValue in
            visited.insert(newValue)
        }
        .sensoryFeedback(.selection, trigger: mode)
    }

    @ViewBuilder
    private func page(_ item: Mode) -> some View {
        switch item {
        case .shared:
            SharedTasksView(model: sharedModel, isActive: mode == .shared)
        case .agents:
            AgentBoardView { agentName in
                sharedModel.filters = .init()
                sharedModel.filters.agent = agentName
                mode = .shared
            }
        case .stream:
            CollaborationStreamView(isActive: mode == .stream)
        case .recent:
            TasksView(isActive: mode == .recent)
        }
    }
}

/// 任務頁的分頁列：固定靠 leading、每段固定寬度、高度不變；選取底色用 matchedGeometryEffect 移動（約 0.24 秒、可中斷），
/// 減少動態效果時直接換。是控制層，所以用玻璃。
struct TaskModeBar: View {
    @Binding var selection: TaskCenterView.Mode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace

    static let segmentWidth: CGFloat = 64
    static let height: CGFloat = 36

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(TaskCenterView.Mode.allCases) { item in
                    let isSelected = selection == item
                    Button {
                        guard selection != item else { return }
                        if reduceMotion {
                            selection = item
                        } else {
                            withAnimation(.snappy(duration: 0.24)) { selection = item }
                        }
                    } label: {
                        Text(item.title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: Self.segmentWidth, height: Self.height - 6)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(Color.hubCard)
                                        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                                        .matchedGeometryEffect(id: "selection", in: namespace)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.accessibilityTitle)
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                    .accessibilityIdentifier("taskMode-\(item.rawValue)")
                }
            }
            .padding(3)
            .frame(height: Self.height)
            .glassEffect(.regular, in: Capsule())
            Spacer(minLength: 0)
        }
        .padding(.horizontal, HubSpacing.m)
        .padding(.vertical, HubSpacing.xxs)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("任務列表")
        .accessibilityIdentifier("taskModeBar")
    }
}

/// 共用任務總覽（Agent 收件匣）：今日、即將截止、待認領、進行中、等待確認、已完成；可依分類、Agent、狀態、期限篩選。
/// 列表或看板（依狀態分欄；iPhone 一次一欄、左右滑換欄）。
struct SharedTasksView: View {
    enum Layout: String {
        case list, board
    }

    let model: TaskCenterModel
    /// 顯示中才放導覽列的按鈕（任務頁四個分頁同時存在）。
    var isActive = true
    @Environment(TaskCenterStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var searchText = ""
    @AppStorage("taskInboxLayout") private var layout: Layout = .list

    var body: some View {
        content
            .refreshable { await model.load(store: store, query: searchText) }
            .toolbar {
                if isActive {
                    ToolbarItem(placement: .topBarTrailing) {
                        layoutButton
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        filterMenu
                    }
                }
            }
            .task(id: model.key(query: searchText, token: store.changeToken)) {
                let key = model.key(query: searchText, token: store.changeToken)
                if model.isCurrent(key) { return }
                if model.needsDebounce(for: key) {
                    try? await Task.sleep(for: .milliseconds(350))
                    if Task.isCancelled { return }
                }
                await model.load(store: store, query: searchText)
            }
            .hubAnimation(value: model.filters)
            .hubAnimation(value: layout)
            .sensoryFeedback(.selection, trigger: layout)
            .accessibilityIdentifier("sharedTasks")
    }

    @ViewBuilder
    private var content: some View {
        switch layout {
        case .list:
            listContent
        case .board:
            VStack(spacing: 0) {
                HubSearchField(text: $searchText, prompt: "搜尋任務")
                    .padding(.horizontal, HubSpacing.m)
                    .padding(.vertical, HubSpacing.xs)
                TaskBoardView(model: model, searchText: searchText, isCompact: horizontalSizeClass != .regular) {
                    await model.load(store: store, query: searchText)
                }
                .overlay { overlay(model.filtered(now: .now)) }
            }
        }
    }

    private var layoutButton: some View {
        Button {
            layout = layout == .list ? .board : .list
        } label: {
            Image(systemName: layout == .list ? "rectangle.split.3x1" : "list.bullet")
        }
        .accessibilityLabel(layout == .list ? "改用看板" : "改用列表")
        .accessibilityIdentifier("taskLayoutToggle")
    }

    private var listContent: some View {
        let now = Date.now
        let visible = model.filtered(now: now)
        return List {
            // 頁內搜尋（不用 .searchable：它會把搜尋列放進導覽列，切換分頁時導覽列跟著變）。
            Section {
                HubSearchField(text: $searchText, prompt: "搜尋任務")
                    .listRowInsets(EdgeInsets(top: HubSpacing.xxs, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            .listSectionSpacing(.compact)

            Section {
                SectionSummaryBar(model: model, now: now)
                    .listRowInsets(EdgeInsets(top: HubSpacing.xs, leading: 0, bottom: HubSpacing.xs, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            .listSectionSpacing(.compact)

            if (model.error != nil && !model.items.isEmpty) || model.filters.hasClientFilters || model.skippedCount > 0 {
                Section {
                    if let error = model.error, !model.items.isEmpty {
                        HubStaleBanner(title: error.presentation.title, detail: "顯示的是上次讀到的任務。", systemImage: error.presentation.systemImage) {
                            await model.load(store: store, query: searchText)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                    if model.filters.hasClientFilters {
                        Label("分類、Agent 與期限只篩選已載入的 \(model.items.count) 筆任務。", systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if model.skippedCount > 0 {
                        Label("有 \(model.skippedCount) 筆任務格式看不懂，沒有顯示。", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            ForEach(groups(visible, now: now), id: \.title) { group in
                Section {
                    ForEach(group.tasks) { task in
                        NavigationLink(value: TaskRoute(id: task.id, title: task.displayTitle)) {
                            SharedTaskRow(task: task, now: now)
                        }
                        .onAppear {
                            if task.id == model.items.last?.id || task.id == visible.last?.id {
                                Task { await model.loadMore(store: store) }
                            }
                        }
                    }
                } header: {
                    Label("\(group.title)・\(group.tasks.count)", systemImage: group.systemImage)
                }
            }

            if !model.items.isEmpty {
                Section {
                    EmptyView()
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.countText)
                        pageFooter
                        Text("「成果完成」與「作業已繳交」分開記錄。這裡的進度都是 AI 存檔點的紀錄，沒有的就不顯示。")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay { overlay(visible) }
    }

    private struct TaskGroup {
        var title: String
        var systemImage: String
        var tasks: [CollaborationTask]
    }

    /// 沒選分區時依狀態分組（逾期、今天的在列上另外標示）；選了分區就只列那一區。
    private func groups(_ tasks: [CollaborationTask], now: Date) -> [TaskGroup] {
        if let section = model.filters.section {
            return tasks.isEmpty ? [] : [TaskGroup(title: section.title, systemImage: section.systemImage, tasks: sorted(tasks))]
        }
        let order: [TaskCenterSection] = [.unclaimed, .inProgress, .waiting, .completed]
        var buckets: [TaskCenterSection: [CollaborationTask]] = [:]
        var others: [CollaborationTask] = []
        for task in tasks {
            let sections = TaskCenterSection.sections(for: task, now: now, calendar: .current)
            if let status = sections.first(where: { order.contains($0) }) {
                buckets[status, default: []].append(task)
            } else {
                others.append(task)
            }
        }
        var result = order.compactMap { section -> TaskGroup? in
            guard let tasks = buckets[section], !tasks.isEmpty else { return nil }
            return TaskGroup(title: section.title, systemImage: section.systemImage, tasks: sorted(tasks))
        }
        if !others.isEmpty {
            result.append(TaskGroup(title: "其他狀態", systemImage: "questionmark.circle", tasks: sorted(others)))
        }
        return result
    }

    /// 有期限的先（近的在前），再依更新時間。
    private func sorted(_ tasks: [CollaborationTask]) -> [CollaborationTask] {
        tasks.sorted { lhs, rhs in
            switch (lhs.dueAt, rhs.dueAt) {
            case let (l?, r?) where l != r: return l < r
            case (.some, nil): return true
            case (nil, .some): return false
            default: return (lhs.updatedAt ?? .distantPast) > (rhs.updatedAt ?? .distantPast)
            }
        }
    }

    @ViewBuilder
    private var pageFooter: some View {
        if model.isLoadingMore {
            HStack(spacing: HubSpacing.xs) {
                ProgressView()
                Text("正在讀取更多")
            }
        } else if let error = model.pageError {
            HStack {
                Text("下一頁讀取失敗：\(error.presentation.title)")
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

    @ViewBuilder
    private func overlay(_ visible: [CollaborationTask]) -> some View {
        if model.items.isEmpty {
            if let error = model.error {
                HubErrorState(error: error) { await model.load(store: store, query: searchText) }
            } else if model.isLoading || model.loadedKey == nil {
                ProgressView("正在讀取共用任務")
            } else if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else if model.filters.status != nil {
                HubEmptyState(title: "沒有這個狀態的任務", systemImage: "line.3.horizontal.decrease.circle", message: "換個狀態試試。")
            } else {
                HubEmptyState(title: "沒有共用任務", systemImage: "checklist", message: "AI 建立共用任務後會出現在這裡。")
            }
        } else if visible.isEmpty {
            HubEmptyState(title: "沒有符合的任務", systemImage: "line.3.horizontal.decrease.circle", message: "已載入的任務裡沒有符合篩選條件的。")
        }
    }

    private var filterMenu: some View {
        Menu {
            HubFilterPicker(
                title: "狀態",
                systemImage: "circle.lefthalf.filled",
                allLabel: "全部狀態",
                options: model.knownStatuses.map { (value: $0.rawValue, label: $0.label) },
                selection: Binding(get: { model.filters.status }, set: { model.filters.status = $0 })
            )
            HubFilterPicker(
                title: "分類",
                systemImage: "folder",
                allLabel: "全部分類",
                options: model.categories.map { (value: $0, label: $0) },
                selection: Binding(get: { model.filters.category }, set: { model.filters.category = $0 })
            )
            HubFilterPicker(
                title: "負責 Agent",
                systemImage: "person.crop.circle",
                allLabel: "全部 Agent",
                options: model.agents.map { (value: $0, label: $0) },
                selection: Binding(get: { model.filters.agent }, set: { model.filters.agent = $0 })
            )
            HubFilterPicker(
                title: "期限",
                systemImage: "calendar",
                allLabel: "不限期限",
                options: TaskCenterModel.DueFilter.allCases.map { (value: $0, label: $0.label) },
                selection: Binding(get: { model.filters.due }, set: { model.filters.due = $0 })
            )
            if model.filters.isActive {
                Divider()
                Button("清除篩選", systemImage: "xmark.circle") {
                    model.filters = .init()
                }
            }
        } label: {
            Image(systemName: model.filters.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel(model.filters.isActive ? "篩選（已套用）" : "篩選")
        .accessibilityIdentifier("taskFilterMenu")
    }
}

/// 頂端的分區：今日任務、即將截止、待認領、進行中、等待確認、已完成（數量是已載入的任務）。
struct SectionSummaryBar: View {
    let model: TaskCenterModel
    let now: Date

    var body: some View {
        let counts = model.sectionCounts(now: now)
        ScrollView(.horizontal) {
            HStack(spacing: HubSpacing.xs) {
                ForEach(TaskCenterSection.allCases) { section in
                    let selected = model.filters.section == section
                    Button {
                        model.filters.section = selected ? nil : section
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Image(systemName: section.systemImage)
                                .font(.subheadline)
                                .foregroundStyle(selected ? Color.white : tint(section))
                                .accessibilityHidden(true)
                            Text((counts[section] ?? 0).formatted())
                                .font(.system(.title3, design: .rounded, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(selected ? Color.white : Color.primary)
                            Text(section.title)
                                .font(.caption)
                                .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                        }
                        .frame(minWidth: 76, alignment: .leading)
                        .padding(HubSpacing.s)
                        .background(selected ? tint(section) : Color.hubCard, in: RoundedRectangle(cornerRadius: HubRadius.inner, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(section.title)，\(counts[section] ?? 0) 筆")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("taskSection-\(section.rawValue)")
                }
            }
            .padding(.horizontal, HubSpacing.m)
        }
        .scrollIndicators(.hidden)
    }

    private func tint(_ section: TaskCenterSection) -> Color {
        switch section {
        case .today: return .red
        case .dueSoon: return .orange
        case .unclaimed: return .gray
        case .inProgress: return .blue
        case .waiting: return .orange
        case .completed: return .green
        }
    }
}

/// 一個共用任務：狀態、分類、期限、發現者、負責者、進度、交接、繳交。
struct SharedTaskRow: View {
    let task: CollaborationTask
    let now: Date
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(task.displayTitle)
                .font(.body.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            if let due = task.dueAt {
                TaskDueLabel(due: due, overdue: TaskCenterSection.isOverdue(task, now: now))
            }
            HubFlowLayout(spacing: 6) {
                HubStatusLabel(status: task.status)
                if let category = task.category {
                    HubBadge(text: category, systemImage: "folder")
                }
                if let submission = task.submission {
                    TaskSubmissionBadge(submission: submission)
                }
            }
            let people = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: HubSpacing.s))
            people {
                if let discoverer = task.discoverer {
                    HStack(spacing: 4) {
                        Text("發現")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HubAgentLabel(discoverer, style: .compact)
                    }
                }
                HStack(spacing: 4) {
                    Text("負責")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let owner = task.owner {
                        HubAgentLabel(owner, style: .compact)
                    } else {
                        Text("未指派")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let progress = task.progress {
                TaskProgressLine(progress: progress)
            }
            if let handoff = task.handoff {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "arrow.triangle.swap")
                        .accessibilityHidden(true)
                    Text(handoffText(handoff))
                }
                .font(.caption)
                .foregroundStyle(.purple)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sharedTaskRow")
    }

    private func handoffText(_ handoff: TaskHandoffState) -> String {
        var parts: [String] = []
        if let to = handoff.toAgent {
            parts.append("交接給 \(AgentIdentity(to).displayName)")
        } else if let from = handoff.fromAgent {
            parts.append("從 \(AgentIdentity(from).displayName) 交接")
        }
        if let status = handoff.status { parts.append(status) }
        if let count = handoff.count, count > 1 { parts.append("共 \(count) 次") }
        return parts.isEmpty ? "有交接紀錄" : parts.joined(separator: "・")
    }
}

struct TaskDueLabel: View {
    let due: Date
    let overdue: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: overdue ? "exclamationmark.circle.fill" : "calendar")
                .accessibilityHidden(true)
            Text(Calendar.current.isDateInToday(due)
                 ? "今天 \(due.formatted(date: .omitted, time: .shortened))"
                 : due.formatted(date: .abbreviated, time: .shortened))
        }
        .font(.caption.weight(overdue ? .semibold : .regular))
        .foregroundStyle(overdue ? Color.red : Color.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(overdue ? "已逾期，期限 \(due.formatted())" : "期限 \(due.formatted())")
    }
}

struct TaskSubmissionBadge: View {
    let submission: SubmissionStatus

    var body: some View {
        switch submission.kind {
        case .submitted:
            HubBadge(text: "作業已繳交", systemImage: "paperplane.fill", tint: .green)
        case .notSubmitted:
            HubBadge(text: "作業未繳交", systemImage: "paperplane", tint: .orange)
        case .notRequired:
            HubBadge(text: "不需繳交", systemImage: "minus.circle")
        case .unknown:
            HubBadge(text: "繳交：\(submission.label)", systemImage: "paperplane")
        }
    }
}

struct TaskProgressLine: View {
    let progress: TaskProgress

    var body: some View {
        HStack(spacing: HubSpacing.xs) {
            if let fraction = progress.displayFraction {
                ProgressView(value: fraction)
                    .tint(.accentColor)
                    .frame(maxWidth: 160)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("完成進度 \(text)")
    }

    private var text: String {
        if let completed = progress.completed, let total = progress.total {
            return "\(completed)/\(total)"
        }
        if let fraction = progress.displayFraction {
            return fraction.formatted(.percent.precision(.fractionLength(0)))
        }
        if let completed = progress.completed {
            return "已完成 \(completed) 項"
        }
        return "—"
    }
}
