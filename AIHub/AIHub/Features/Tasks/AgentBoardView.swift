import SwiftUI
import HubKit

/// Agent 看板：每個 Agent 手上的共用任務、等待確認、待接手的交接。
/// Agent 清單來自 overview（後端登記的 Agent）；「啟用」是後端設定、不是在線，最後心跳有紀錄才顯示。
/// 任務數只算這裡載入的共用任務（畫面會寫是幾筆）。
struct AgentBoardView: View {
    /// 打開共用任務列表並篩選這個 Agent（顯示名稱）。
    let showTasks: (String) -> Void

    @Environment(HubStore.self) private var hub
    @Environment(TaskCenterStore.self) private var store
    @State private var model = TaskCenterModel()

    var body: some View {
        let agents = hub.overview.value?.agents ?? []
        let board = AgentBoard.build(agents: agents, tasks: model.items)
        List {
            Section {
                Label {
                    Text(noteText)
                } icon: {
                    Image(systemName: "info.circle")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                if let error = hub.overview.error, hub.overview.value != nil {
                    HubStaleBanner(title: error.presentation.title, detail: "Agent 清單是上次讀到的。", systemImage: error.presentation.systemImage) {
                        await hub.refreshOverview()
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                if let error = model.error, !model.items.isEmpty {
                    HubStaleBanner(title: error.presentation.title, detail: "任務是上次讀到的。", systemImage: error.presentation.systemImage) {
                        await model.load(store: store, query: "")
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }

            ForEach(board.rows) { row in
                Section {
                    AgentBoardRowView(row: row) {
                        showTasks(AgentIdentity(row.agent).displayName)
                    }
                }
            }

            if !board.unassigned.isEmpty {
                Section {
                    ForEach(board.unassigned.prefix(5)) { task in
                        NavigationLink(value: TaskRoute(id: task.id, title: task.displayTitle)) {
                            CompactTaskLine(task: task)
                        }
                    }
                } header: {
                    Label("沒有負責 Agent・\(board.unassigned.count)", systemImage: "tray")
                } footer: {
                    if board.unassigned.count > 5 {
                        Text("另外還有 \(board.unassigned.count - 5) 筆，請到「共用」查看。")
                    }
                }
            }

            if !model.items.isEmpty || model.fetchedAt != nil {
                Section {
                    EmptyView()
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if model.isLoadingMore {
                            HStack(spacing: HubSpacing.xs) {
                                ProgressView()
                                Text("正在讀取更多任務")
                            }
                        } else if let error = model.pageError {
                            HStack {
                                Text("下一頁讀取失敗：\(error.presentation.title)")
                                Button("重試") { Task { await model.loadMore(store: store) } }
                                    .buttonStyle(.borderless)
                            }
                        } else if model.nextOffset != nil {
                            Button("讀取更多任務，讓數字更完整") { Task { await model.loadMore(store: store) } }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("agentBoardLoadMore")
                        }
                        if let fetchedAt = model.fetchedAt {
                            HubTimestampText(fetchedAt, prefix: "任務取得於 ")
                        }
                        if let fetched = hub.overview.fetchedAt {
                            HubTimestampText(fetched, prefix: "Agent 清單取得於 ")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay { overlay(board: board) }
        .refreshable {
            await hub.refreshOverview()
            await model.load(store: store, query: "")
        }
        .task {
            await hub.refreshOverviewIfStale()
        }
        .task(id: store.changeToken) {
            let key = model.key(query: "", token: store.changeToken)
            if model.isCurrent(key) { return }
            await model.load(store: store, query: "")
        }
        .accessibilityIdentifier("agentBoard")
    }

    private var noteText: String {
        let loaded = model.items.count.formatted()
        var text = "「啟用」是後端的設定，不代表 Agent 現在在線；最後心跳有紀錄才顯示。任務數只算已載入的 \(loaded) 筆共用任務"
        if let total = model.total {
            text += "（共 \(total.formatted()) 筆）"
        }
        return text + "。"
    }

    @ViewBuilder
    private func overlay(board: AgentBoard) -> some View {
        if board.rows.isEmpty, board.unassigned.isEmpty {
            if let error = hub.overview.error ?? model.error {
                HubErrorState(error: error) {
                    await hub.refreshOverview()
                    await model.load(store: store, query: "")
                }
            } else if hub.overview.value == nil || model.loadedKey == nil {
                ProgressView("正在讀取 Agent 與任務")
            } else {
                HubEmptyState(title: "沒有 Agent", systemImage: "person.2", message: "後端還沒有登記 Agent，也沒有共用任務。")
            }
        }
    }
}

/// 一個 Agent：身分、後端設定、心跳、各狀態數量、手上的任務、待接手的交接。
private struct AgentBoardRowView: View {
    let row: AgentBoardRow
    let showTasks: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: HubSpacing.xs) {
                HubAgentLabel(row.agent)
                    .font(.headline)
                Spacer(minLength: 0)
                if let agent = row.registered {
                    HubBadge(text: agent.enabled ? "已啟用" : "已停用", systemImage: agent.enabled ? "checkmark.circle" : "pause.circle", tint: agent.enabled ? .green : .secondary)
                } else {
                    HubBadge(text: "未登記", systemImage: "questionmark.circle", tint: .orange)
                }
            }
            .accessibilityElement(children: .combine)

            VStack(alignment: .leading, spacing: 2) {
                if let agent = row.registered {
                    if agent.identityScope.isSharedAccount {
                        Label("共用帳號", systemImage: "person.2")
                    }
                    if let lastSeen = agent.lastSeen {
                        Label("最後心跳：\(HubTime.relative(lastSeen))", systemImage: "waveform.path.ecg")
                    } else {
                        Label("沒有心跳紀錄", systemImage: "waveform.path.ecg")
                    }
                } else {
                    Label("只出現在任務上，後端沒有登記這個 Agent。", systemImage: "info.circle")
                }
                if let last = row.lastTaskActivity {
                    Label("任務最近更新：\(HubTime.relative(last))", systemImage: "clock")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            HStack(spacing: HubSpacing.xs) {
                countTile(.active, tint: .blue)
                countTile(.waiting, tint: .orange)
                countTile(.done, tint: .green)
                if row.count(.stopped) > 0 {
                    countTile(.stopped, tint: .red)
                }
            }

            let open = row.openTasks
            if !open.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(open.prefix(3)) { task in
                        NavigationLink(value: TaskRoute(id: task.id, title: task.displayTitle)) {
                            CompactTaskLine(task: task)
                        }
                        .buttonStyle(.plain)
                    }
                    if open.count > 3 {
                        Text("還有 \(open.count - 3) 筆")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !row.incomingHandoffs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("待接手的交接・\(row.incomingHandoffs.count)", systemImage: "arrow.triangle.swap")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.purple)
                    ForEach(row.incomingHandoffs.prefix(3)) { task in
                        NavigationLink(value: TaskRoute(id: task.id, title: task.displayTitle)) {
                            HStack(spacing: 4) {
                                if let from = task.handoff?.fromAgent {
                                    HubAgentLabel(from, style: .compact)
                                    Image(systemName: "arrow.forward")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel("交給")
                                }
                                Text(task.displayTitle)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !row.tasks.isEmpty {
                Button {
                    showTasks()
                } label: {
                    Label("看 \(AgentIdentity(row.agent).displayName) 的全部任務", systemImage: "list.bullet")
                        .font(.subheadline)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("agentShowTasks-\(row.id)")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agentBoardRow-\(row.id)")
    }

    private func countTile(_ column: TaskBoardColumn, tint: Color) -> some View {
        let count = row.count(column)
        return VStack(alignment: .leading, spacing: 2) {
            Text(count.formatted())
                .font(.system(.title3, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(count > 0 ? tint : Color.secondary)
            Text(column.title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(HubSpacing.xs)
        .background(Color.hubInset, in: RoundedRectangle(cornerRadius: HubRadius.chip, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(column.title) \(count) 筆")
    }
}

/// 一行的任務：狀態圖示、標題、期限。
struct CompactTaskLine: View {
    let task: CollaborationTask

    var body: some View {
        HStack(spacing: HubSpacing.xs) {
            Image(systemName: task.status.systemImage)
                .foregroundStyle(task.status.tint)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.displayTitle)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(task.status.label)
                    if let due = task.dueAt {
                        Text(due.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
