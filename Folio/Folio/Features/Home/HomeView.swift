import SwiftData
import SwiftUI

/// 首頁：每日總覽，不是頁面清單。日期、問候、搜尋入口，下面每一塊都是同樣的卡片：
/// 需要處理的修改、今日待辦、收藏、最近編輯、最近瀏覽。右上角可以直接寫一篇新筆記。
struct HomeView: View {
    var openSearch: () -> Void

    @Environment(SyncEngine.self) private var sync
    @Environment(Outbox.self) private var outbox
    @Environment(\.modelContext) private var context
    @Environment(\.openRoute) private var openRoute
    @Environment(\.zoomNamespace) private var zoom
    @AppStorage(SettingsKeys.displayName) private var displayName = ""
    @AppStorage(SettingsKeys.newNoteParent) private var newNoteParent = ""

    @Query(filter: #Predicate<PageRecord> { $0.kindRaw == "page" }, sort: \PageRecord.lastEditedTime, order: .reverse)
    private var pages: [PageRecord]
    @Query(filter: #Predicate<PageRecord> { $0.isFavorite }, sort: \PageRecord.favoriteOrder)
    private var favorites: [PageRecord]

    @State private var tasks: [TodayTask] = []
    @State private var showsChanges = false
    @State private var pickingParent = false

    private var recentEdits: [PageRecord] {
        Array(pages.lazy.filter { !$0.isDatabaseRow }.prefix(5))
    }

    private var recentViews: [PageRecord] {
        pages.filter { $0.lastViewedAt != nil }
            .sorted { ($0.lastViewedAt ?? .distantPast) > ($1.lastViewedAt ?? .distantPast) }
            .prefix(5)
            .map { $0 }
    }

    private var isSample: Bool { !sync.isConnected && pages.contains(where: \.isSample) }

    /// 頁面有變（同步、編輯、勾選）就重算待辦
    private var tasksToken: TasksToken {
        TasksToken(edited: pages.first?.lastEditedTime, synced: sync.lastSyncedAt, count: pages.count, pending: outbox.pendingCount)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.cardSpacing) {
                header
                askField
                if isSample { SampleBanner().padding(.horizontal, 4) }
                if outbox.attentionCount > 0 { attentionCard }
                if !tasks.isEmpty {
                    TodayTasksCard(tasks: tasks) { task in
                        TodayTasks.complete(task, context: context, outbox: outbox, sync: sync)
                    }
                }
                if !favorites.isEmpty { favoritesCard }
                if !recentEdits.isEmpty { pageCard("最近編輯", systemImage: "clock", pages: recentEdits) }
                if !recentViews.isEmpty { pageCard("最近瀏覽", systemImage: "eye", pages: recentViews) }
                if pages.isEmpty { emptyState }
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.bottom, 32)
            .readableColumn()
            .animation(Motion.snappy, value: tasks.map(\.id))
            .animation(Motion.snappy, value: outbox.attentionCount)
        }
        .groupedBackground()
        .refreshable { await sync.refresh() }
        .task(id: tasksToken) {
            // 剛勾完的先留著打勾的樣子，一下子再收掉
            if !tasks.isEmpty { try? await Task.sleep(for: .milliseconds(700)) }
            guard !Task.isCancelled else { return }
            tasks = TodayTasks.load(context: context)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { SyncStatusView() }
            ToolbarItem(placement: .topBarTrailing) {
                Button("新增筆記", systemImage: "square.and.pencil", action: newNote)
                    .disabled(!canWrite)
            }
        }
        .sheet(isPresented: $showsChanges) {
            NavigationStack { PendingChangesView() }
        }
        .sheet(isPresented: $pickingParent) {
            PagePickerSheet(title: "新筆記放在哪裡", kind: .page, selectedID: newNoteParent.nilIfEmpty,
                            message: "新筆記會建立在選的頁面底下。", offersRemember: true) { parent, remember in
                if remember { newNoteParent = parent.notionID }
                // 等選單收起來再打開新頁面
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    create(under: parent)
                }
            }
        }
        .navigationTitle("")
        .toolbarTitleDisplayMode(.inline)
    }

    /// 沒連接時只有示範資料可以寫（寫在本機，不會送出）
    private var canWrite: Bool { sync.isConnected || isSample }

    private func newNote() {
        let id = newNoteParent
        if !id.isEmpty {
            var descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.notionID == id })
            descriptor.fetchLimit = 1
            if let parent = try? context.fetch(descriptor).first {
                create(under: parent)
                return
            }
        }
        pickingParent = true
    }

    private func create(under parent: PageRecord) {
        let id = PageWriter.createNote(under: parent, context: context, outbox: outbox)
        openRoute(.page(id, edit: true))
    }

    private var header: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 4) {
                Text(context.date, format: .dateTime.month().day().weekday(.wide))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(greeting(at: context.date))
                    .font(Typography.pageTitle)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .padding(.top, 8)
        .padding(.horizontal, 4)
    }

    private func greeting(at date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        let base = switch hour {
        case 5..<11: "早安"
        case 11..<14: "午安"
        case 14..<18: "午後好"
        default: "晚上好"
        }
        let name = displayName.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? base + "。" : "\(base)，\(name)。"
    }

    private var askField: some View {
        Button(action: openSearch) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                Text("搜尋，或試試「上週的筆記」")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("搜尋你的筆記")
    }

    /// 有修改被 Notion 拒絕或衝突：放在最上面，點了去處理
    private var attentionCard: some View {
        Button { showsChanges = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(outbox.attentionCount.formatted()) 項修改需要你確認")
                        .font(.body.weight(.medium))
                    Text("Notion 上的內容也改過了，或是修改沒有送成功。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .card()
            .contentShape(.rect(cornerRadius: Metrics.cardCorner))
        }
        .buttonStyle(.plain)
        .transition(.opacity)
    }

    private var favoritesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader("收藏", systemImage: "star")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(favorites) { page in
                        let route = Route.record(page, zoom: true)
                        Button { openRoute(route) } label: {
                            FavoriteChip(page: page)
                        }
                        .buttonStyle(.plain)
                        .zoomSource(route, in: zoom)
                        .contextMenu { PageContextMenu(page: page) }
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollClipDisabled()
        }
        .card()
    }

    private func pageCard(_ title: String, systemImage: String, pages: [PageRecord]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            CardHeader(title, systemImage: systemImage)
                .padding(.bottom, 4)
            ForEach(pages) { page in
                let route = Route.record(page, zoom: true)
                Button { openRoute(route) } label: {
                    PageRow(page: page, showsTime: true)
                }
                .buttonStyle(.plain)
                .zoomSource(route, in: zoom)
                .contextMenu { PageContextMenu(page: page) }
                if page.notionID != pages.last?.notionID { CardDivider(leading: 38) }
            }
        }
        .card()
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("還沒有頁面").font(.headline)
            Text(sync.isConnected ? "在 Notion 把頁面分享給整合後，下拉重新整理。" : "到設定連接 Notion。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .card()
    }
}

private struct TasksToken: Hashable {
    var edited: Date?
    var synced: Date?
    var count: Int
    var pending: Int
}

struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }
}

private struct FavoriteChip: View {
    let page: PageRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageIcon(page: page, size: 22)
            Text(page.displayTitle)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(width: 136, height: 96, alignment: .topLeading)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: .rect(cornerRadius: Metrics.corner))
        .contentShape(.rect(cornerRadius: Metrics.corner))
    }
}

/// 示範資料提示
struct SampleBanner: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "info.circle")
            Text("目前顯示的是示範資料。到「設定 › Notion」連接自己的工作區。")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
