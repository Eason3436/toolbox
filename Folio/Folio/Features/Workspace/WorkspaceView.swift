import SwiftData
import SwiftUI

/// 工作區樹：保留 Notion 原本的階層。最上層是整合看得到、但上層看不到的頁面
struct WorkspaceTree {
    let roots: [PageRecord]
    let children: [String: [PageRecord]]

    init(_ records: [PageRecord]) {
        let visible = records.filter { !$0.isDatabaseRow }
        let ids = Set(visible.map(\.notionID))
        var children: [String: [PageRecord]] = [:]
        var roots: [PageRecord] = []
        for record in visible {
            if let parent = record.parentID, ids.contains(parent), parent != record.notionID {
                children[parent, default: []].append(record)
            } else {
                roots.append(record)
            }
        }
        let order: (PageRecord, PageRecord) -> Bool = {
            $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending
        }
        self.roots = roots.sorted(by: order)
        self.children = children.mapValues { $0.sorted(by: order) }
    }
}

struct WorkspaceView: View {
    @Environment(SyncEngine.self) private var sync
    @Query private var records: [PageRecord]
    @Query(filter: #Predicate<PageRecord> { $0.isFavorite }, sort: \PageRecord.favoriteOrder)
    private var favorites: [PageRecord]
    @State private var expanded: Set<String> = []

    var body: some View {
        let tree = WorkspaceTree(records)
        List {
            if !favorites.isEmpty {
                Section("收藏") {
                    ForEach(favorites) { page in
                        NavigationLink(value: Route.record(page)) { PageRow(page: page) }
                            .contextMenu { PageContextMenu(page: page) }
                    }
                }
            }
            Section(sync.workspaceName ?? "頁面") {
                ForEach(tree.roots) { page in
                    WorkspaceNode(page: page, tree: tree, expanded: $expanded)
                }
            }
        }
        .listStyle(.insetGrouped)
        .animation(Motion.snappy, value: expanded)
        .navigationTitle("工作區")
        .refreshable { await sync.refresh() }
        .overlay {
            if records.isEmpty {
                ContentUnavailableView("還沒有頁面", systemImage: "square.stack",
                                       description: Text(sync.isConnected ? "在 Notion 把頁面分享給整合後，下拉重新整理。" : "到設定連接 Notion。"))
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { SyncStatusView() }
        }
    }
}

/// 一個節點：可以展開看子頁面，點標題打開
private struct WorkspaceNode: View {
    let page: PageRecord
    let tree: WorkspaceTree
    @Binding var expanded: Set<String>
    @Environment(\.modelContext) private var context

    private var kids: [PageRecord] { tree.children[page.notionID] ?? [] }

    var body: some View {
        if kids.isEmpty {
            row
        } else {
            DisclosureGroup(isExpanded: binding) {
                ForEach(kids) { child in
                    WorkspaceNode(page: child, tree: tree, expanded: $expanded)
                }
            } label: {
                row
            }
        }
    }

    private var row: some View {
        NavigationLink(value: Route.record(page)) { PageRow(page: page) }
            .contextMenu { PageContextMenu(page: page) }
            .swipeActions(edge: .trailing) {
                Button {
                    Favorites.toggle(page, context: context)
                } label: {
                    Label(page.isFavorite ? "取消收藏" : "收藏", systemImage: page.isFavorite ? "star.slash" : "star")
                }
                .tint(.yellow)
            }
    }

    private var binding: Binding<Bool> {
        Binding(
            get: { expanded.contains(page.notionID) },
            set: { isOn in
                if isOn { expanded.insert(page.notionID) } else { expanded.remove(page.notionID) }
            }
        )
    }
}
