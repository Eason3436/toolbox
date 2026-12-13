import SwiftUI
import HubKit

/// 總覽：指標、任務狀態、近期工作、Agent 狀態。全部來自 overview 的真實回應。
struct OverviewView: View {
    @Environment(HubStore.self) private var hub
    @Environment(AppRouter.self) private var router

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HubSpacing.l) {
                switch hub.overview.phase {
                case .loading:
                    HubLoadingPlaceholder(text: "正在讀取總覽…")
                case .failed(let error):
                    HubErrorState(error: error) { await hub.refreshOverview() }
                        .containerRelativeFrame(.vertical) { length, _ in length * 0.7 }
                case .loaded(let overview):
                    OverviewStatusBanners()
                    OverviewMetrics(overview: overview)
                    TaskStatusCard(overview: overview)
                    RecentWorkspacesCard(workspaces: overview.workspaces) {
                        router.showWorkspacesTab()
                    }
                    AgentsSummaryCard(agents: overview.agents)
                    HubFreshnessFooter(capturedAt: overview.capturedAt, fetchedAt: hub.overview.fetchedAt)
                }
            }
            .padding(.horizontal, HubSpacing.m)
            .padding(.bottom, HubSpacing.l)
        }
        .background(Color.hubBackground)
        .navigationTitle("總覽")
        .refreshable { await hub.refreshOverview() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HubRefreshButton()
            }
        }
    }
}

/// 工具列的更新鍵（下拉更新之外的明確入口）。
struct HubRefreshButton: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        Button {
            Task { await hub.refreshOverview() }
        } label: {
            if hub.overview.isLoading {
                ProgressView()
            } else {
                Image(systemName: "arrow.clockwise")
            }
        }
        .disabled(hub.overview.isLoading)
        .accessibilityLabel(hub.overview.isLoading ? "正在更新" : "更新")
    }
}

/// 讀取中的佔位（不偽造長時間動畫）。
struct HubLoadingPlaceholder: View {
    let text: String

    var body: some View {
        VStack(spacing: HubSpacing.s) {
            ProgressView()
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, HubSpacing.l * 3)
        .accessibilityElement(children: .combine)
    }
}

/// 有資料時的提示：離線、更新失敗、部分資料無法顯示、虛構資料。
struct OverviewStatusBanners: View {
    @Environment(HubStore.self) private var hub
    @Environment(ConnectivityMonitor.self) private var connectivity
    @Environment(\.isUsingFixtures) private var isUsingFixtures

    var body: some View {
        VStack(spacing: HubSpacing.xs) {
            if isUsingFixtures {
                HubStaleBanner(title: "虛構資料（UI 測試）", detail: "這不是伺服器回應，只在 Debug 的 UI 測試出現。", systemImage: "testtube.2")
            }
            if !connectivity.isOnline {
                HubStaleBanner(title: "目前離線", detail: lastUpdatedText, systemImage: "wifi.slash")
            } else if let error = hub.overview.error {
                HubStaleBanner(title: "無法更新：\(error.presentation.title)", detail: lastUpdatedText, systemImage: error.presentation.systemImage) {
                    await hub.refreshOverview()
                }
            }
            if let skipped = hub.overview.value?.skippedItemCount, skipped > 0 {
                HubStaleBanner(title: "部分資料無法顯示", detail: "有 \(skipped) 筆項目的格式和 App 預期的不同，已略過。", systemImage: "doc.badge.gearshape")
            }
        }
    }

    private var lastUpdatedText: String? {
        hub.overview.fetchedAt.map { "顯示的是 \(HubTime.relative($0))取得的資料" }
    }
}

private struct OverviewMetrics: View {
    let overview: OverviewResponse
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: HubSpacing.s), GridItem(.flexible(), spacing: HubSpacing.s)]
        LazyVGrid(columns: columns, spacing: HubSpacing.s) {
            HubMetricCard(title: "工作區", value: overview.workspaceCount, systemImage: "folder", tint: .accentColor)
            HubMetricCard(title: "版本", value: overview.revisionCount, systemImage: "clock.arrow.circlepath", tint: .indigo)
            HubMetricCard(title: "Hub 記憶", value: overview.memoryCount, systemImage: "brain", footnote: "整個 Hub 的總數", tint: .pink)
            HubMetricCard(
                title: "啟用的 Agent",
                value: overview.enabledAgentCount,
                systemImage: "point.3.connected.trianglepath.dotted",
                footnote: "共 \(overview.agents.count) 個；啟用不代表在線",
                tint: .teal
            )
        }
    }
}

/// 任務狀態比例條＋圖例。數字來自 task_counts（全部任務），不是最近 100 筆。
private struct TaskStatusCard: View {
    let overview: OverviewResponse

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("任務狀態", systemImage: "checklist") {
                if let total = overview.totalTaskCount {
                    Text("共 \(total.formatted()) 筆")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            let counts = overview.sortedTaskCounts
            if counts.isEmpty {
                Text(overview.taskCounts == nil ? "伺服器沒有提供任務統計。" : "目前沒有任務。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                TaskProportionBar(counts: counts)
                    .frame(height: 10)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("任務狀態比例")
                    .accessibilityValue(counts.map { "\($0.status.label) \($0.count) 筆" }.joined(separator: "，"))
                VStack(alignment: .leading, spacing: HubSpacing.xs) {
                    ForEach(counts, id: \.status) { item in
                        HStack {
                            Label {
                                Text(item.status.label)
                                    .foregroundStyle(item.status.isKnown ? .primary : .secondary)
                            } icon: {
                                Image(systemName: item.status.systemImage)
                                    .foregroundStyle(item.status.tint)
                            }
                            if !item.status.isKnown {
                                Text("未知狀態")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Text(item.count.formatted())
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .hubCard()
    }
}

private struct TaskProportionBar: View {
    let counts: [(status: TaskStatus, count: Int)]

    var body: some View {
        let total = max(1, counts.reduce(0) { $0 + $1.count })
        GeometryReader { proxy in
            HStack(spacing: 2) {
                ForEach(counts, id: \.status) { item in
                    Rectangle()
                        .fill(item.status.fill)
                        .frame(width: max(3, (proxy.size.width - CGFloat(counts.count - 1) * 2) * CGFloat(item.count) / CGFloat(total)))
                }
            }
            .clipShape(Capsule())
        }
    }
}

private struct RecentWorkspacesCard: View {
    let workspaces: [WorkspaceSummary]
    let showAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("近期工作", systemImage: "clock") {
                if !workspaces.isEmpty {
                    Button("全部", action: showAll)
                        .font(.subheadline)
                }
            }
            if workspaces.isEmpty {
                Text("還沒有工作區。AI 透過 MCP 建立工作區後會出現在這裡。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(workspaces.prefix(4).enumerated()), id: \.element.id) { index, workspace in
                        if index > 0 {
                            Divider()
                        }
                        NavigationLink(value: WorkspaceRoute(id: workspace.id, title: workspace.displayTitle)) {
                            RecentWorkspaceRow(workspace: workspace)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .hubCard()
    }
}

private struct RecentWorkspaceRow: View {
    let workspace: WorkspaceSummary

    var body: some View {
        HStack(spacing: HubSpacing.s) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(workspace.displayTitle)
                        .font(.body.weight(.medium))
                        .lineLimit(2)
                    if workspace.visibility.isPrivate {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("私人")
                    }
                }
                HStack(spacing: HubSpacing.xs) {
                    if let editor = workspace.lastEditor {
                        HubAgentLabel(editor, style: .compact)
                    } else {
                        Text("尚無版本").font(.caption).foregroundStyle(.secondary)
                    }
                    if let activity = workspace.lastActivity {
                        Text(HubTime.relative(activity))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: HubSpacing.xs)
            if workspace.revision > 0 {
                Text("第 \(workspace.revision) 版")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.forward")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, HubSpacing.s)
        .contentShape(Rectangle())
    }
}

private struct AgentsSummaryCard: View {
    let agents: [HubAgent]

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("Agent", systemImage: "point.3.connected.trianglepath.dotted")
            if agents.isEmpty {
                Text("伺服器沒有回傳 Agent 清單。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(agents) { agent in
                    AgentStatusRow(agent: agent)
                }
            }
        }
        .hubCard()
    }
}

/// 一個 Agent 的狀態：啟用（後端設定）＋最後心跳；共用帳號要標明。
struct AgentStatusRow: View {
    let agent: HubAgent

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HubSpacing.s) {
            HubAgentLabel(agent.id)
            if agent.identityScope.isSharedAccount {
                HubBadge(text: "共用帳號", systemImage: "person.2", tint: .orange)
            }
            Spacer(minLength: HubSpacing.xs)
            VStack(alignment: .trailing, spacing: 2) {
                Label(agent.enabled ? "已啟用" : "已停用", systemImage: agent.enabled ? "checkmark.circle" : "pause.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(agent.enabled ? Color.green : Color.secondary)
                Text(agent.lastSeen.map { "心跳 \(HubTime.relative($0))" } ?? "尚無心跳紀錄")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
