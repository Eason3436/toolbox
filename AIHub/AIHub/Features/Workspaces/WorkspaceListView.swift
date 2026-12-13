import SwiftUI
import HubKit

/// 工作區列表：搜尋、排序；總數來自 workspace_count，列表最多 100 筆時清楚標示。
struct WorkspaceListView: View {
    @Environment(HubStore.self) private var hub
    @State private var query = ""
    @State private var sort: SortOrder = .recent

    enum SortOrder: String, CaseIterable, Identifiable {
        case recent, title
        var id: Self { self }
        var label: String {
            switch self {
            case .recent: return "近期活動"
            case .title: return "標題"
            }
        }
    }

    var body: some View {
        List {
            if case .loading = hub.overview.phase {
                HubSkeletonListSection(label: "正在讀取工作區")
            }
            if case .loaded(let overview) = hub.overview.phase {
                Section {
                    OverviewStatusBanners()
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                .listSectionSpacing(.compact)

                let items = filtered(overview.workspaces)
                Section {
                    ForEach(items) { workspace in
                        NavigationLink(value: WorkspaceRoute(id: workspace.id, title: workspace.displayTitle)) {
                            WorkspaceRow(workspace: workspace)
                        }
                    }
                } footer: {
                    footer(for: overview, shown: items.count)
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            switch hub.overview.phase {
            case .loading:
                EmptyView()
            case .failed(let error):
                HubErrorState(error: error) { await hub.refreshOverview() }
            case .loaded(let overview):
                if overview.workspaces.isEmpty {
                    HubEmptyState(title: "還沒有工作區", systemImage: "folder", message: "AI 透過 MCP 建立並保存工作區後，會出現在這裡。")
                } else if !query.isEmpty, filtered(overview.workspaces).isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .navigationTitle("工作區")
        .searchable(text: $query, prompt: "搜尋工作區標題")
        .refreshable { await hub.refreshOverview() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HubRefreshButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("排序", selection: $sort) {
                        ForEach(SortOrder.allCases) { order in
                            Text(order.label).tag(order)
                        }
                    }
                } label: {
                    Label("排序", systemImage: "arrow.up.arrow.down")
                }
            }
        }
        .hubAnimation(value: sort)
    }

    private func filtered(_ workspaces: [WorkspaceSummary]) -> [WorkspaceSummary] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let matching = trimmed.isEmpty
            ? workspaces
            : workspaces.filter { $0.displayTitle.localizedStandardContains(trimmed) }
        switch sort {
        case .recent:
            return matching // 伺服器已依近期活動排序
        case .title:
            return matching.sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
        }
    }

    @ViewBuilder
    private func footer(for overview: OverviewResponse, shown: Int) -> some View {
        if overview.isWorkspaceListTruncated {
            if let total = overview.workspaceCount {
                Text("列表只包含最近 \(overview.workspaces.count) 個工作區，共有 \(total.formatted()) 個。")
            } else {
                Text("列表只包含最近 \(overview.workspaces.count) 個工作區，伺服器沒有提供總數。")
            }
        } else if let total = overview.workspaceCount {
            Text(query.isEmpty ? "共 \(total.formatted()) 個工作區" : "符合 \(shown) 個")
        }
    }
}

/// 工作區列表的一列。大字級時改成直向排列，不裁切。
struct WorkspaceRow: View {
    let workspace: WorkspaceSummary
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(workspace.displayTitle)
                    .font(.headline)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                if workspace.visibility.isPrivate {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("私人")
                }
                Spacer(minLength: HubSpacing.xs)
                Text(workspace.revision > 0 ? "第 \(workspace.revision) 版" : "無版本")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: HubSpacing.xs))
            layout {
                if let editor = workspace.lastEditor {
                    HubAgentLabel(editor, style: .compact)
                } else {
                    Text("尚無版本")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let activity = workspace.lastActivity {
                    Text(HubTime.relative(activity))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: HubSpacing.s) {
                Label(workspace.syncMode.label, systemImage: workspace.syncMode.systemImage)
                if let pending = workspace.pendingSteps, pending > 0 {
                    Label("\(pending) 項待辦", systemImage: "list.bullet")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
