import SwiftUI
import HubKit

/// 異動紀錄（伺服器的 `audit`）：依日期分組，可以只看某個 Agent。只顯示，不修改。
struct AgentAuditView: View {
    let initialAgentID: String?

    @Environment(HubStore.self) private var hub
    @State private var filter: String?

    init(agentID: String?) {
        initialAgentID = agentID
        _filter = State(initialValue: agentID)
    }

    private struct DayGroup: Identifiable {
        let id: String
        let title: String
        let entries: [AgentAuditEntry]
    }

    var body: some View {
        Group {
            switch hub.agents.phase {
            case .loading:
                HubLoadingPlaceholder(text: "正在讀取異動紀錄")
            case .failed(let error):
                HubErrorState(error: error) { await hub.refreshAgents() }
            case .loaded(let response):
                list(response)
            }
        }
        .background(Color.hubBackground)
        .navigationTitle(filter.map { "\(AgentIdentity($0).displayName) 的異動" } ?? "異動紀錄")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                filterMenu
            }
            ToolbarItem(placement: .topBarTrailing) {
                HubRefreshButton(scope: .agents)
            }
        }
        .task { await hub.refreshAgentsIfStale() }
    }

    private func list(_ response: AgentsResponse) -> some View {
        let entries = filter.map { response.audit(for: $0) } ?? response.audit
        let groups = Self.groups(entries)
        return List {
            if entries.isEmpty {
                Section {
                    Text(filter == nil ? "伺服器沒有回傳異動紀錄。" : "這個 Agent 沒有異動紀錄。")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(groups) { group in
                Section(group.title) {
                    ForEach(group.entries) { entry in
                        AgentAuditRow(entry: entry, response: response, showsAgent: filter == nil, timeStyle: .time)
                    }
                }
            }
            Section {
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let error = hub.agents.error {
                        Text("更新失敗：\(error.presentation.title)。下面是先前讀到的紀錄。")
                            .foregroundStyle(.orange)
                    }
                    Text("紀錄由伺服器提供，App 只顯示、不修改；顯示的是伺服器這次回傳的筆數（\(response.audit.count.formatted()) 筆）。看起來像金鑰或 token 的內容會遮住。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await hub.refreshAgents() }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Agent", selection: $filter) {
                Text("全部").tag(String?.none)
                ForEach(hub.agents.value?.agents ?? []) { agent in
                    Text(AgentIdentity(agent.id).displayName).tag(String?.some(agent.id))
                }
            }
        } label: {
            Image(systemName: filter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel("篩選 Agent")
    }

    /// 依這台 iPhone 的日期分組；沒有時間的放最後。
    private static func groups(_ entries: [AgentAuditEntry]) -> [DayGroup] {
        let calendar = Calendar.current
        var order: [String] = []
        var buckets: [String: (title: String, entries: [AgentAuditEntry])] = [:]
        for entry in entries {
            let key: String
            let title: String
            if let at = entry.at {
                let day = calendar.startOfDay(for: at)
                key = String(Int(day.timeIntervalSince1970))
                title = day.formatted(date: .complete, time: .omitted)
            } else {
                key = "unknown"
                title = "時間不明"
            }
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = (title, [])
            }
            buckets[key]?.entries.append(entry)
        }
        let known = order.filter { $0 != "unknown" }
        let sorted = known + (order.contains("unknown") ? ["unknown"] : [])
        return sorted.compactMap { key in
            buckets[key].map { DayGroup(id: key, title: $0.title, entries: $0.entries) }
        }
    }
}

/// 一筆異動：誰、做了什麼、改了哪些欄位。
struct AgentAuditRow: View {
    enum TimeStyle { case time, relative }

    let entry: AgentAuditEntry
    let response: AgentsResponse?
    var showsAgent = true
    var timeStyle: TimeStyle = .time

    @Environment(SessionStore.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: HubSpacing.xs) {
                if showsAgent {
                    HubAgentLabel(entry.agentID, style: .compact)
                }
                Text(AgentText.action(entry.action))
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: HubSpacing.xs)
                if let at = entry.at {
                    Text(timeStyle == .time ? at.formatted(date: .omitted, time: .shortened) : HubTime.relative(at))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if !entry.changes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(entry.changes, id: \.self) { change in
                        Text(AgentText.change(change, in: response))
                            .font(.subheadline)
                    }
                }
            }
            if let actor = AgentText.actor(entry.actor, account: session.account) {
                Label("操作者：\(actor)", systemImage: "person")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let note = entry.note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !entry.extra.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(entry.extra, id: \.self) { field in
                        Text("\(field.key)：\(AgentText.value(field.value, field: field.key, in: response))")
                    }
                }
                .font(.caption.monospaced())
                .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
