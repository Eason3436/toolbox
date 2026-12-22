import SwiftUI
import HubKit

/// 設定頁的「Agent 管理」區：讀 `agents`，每個 Agent 進入管理畫面，最後是異動紀錄。
/// 能不能編輯完全照伺服器的 `manageable`，這裡不寫死任何 Agent。
struct AgentManagementSection: View {
    @Environment(HubStore.self) private var hub
    @Environment(SessionStore.self) private var session
    /// 展開的品牌（Claude 有 claude／claude_code／duet 等多個連線時）。
    @State private var expandedGroups: Set<String> = []

    private static let skeletonWidths: [CGFloat] = [88, 72, 104]

    var body: some View {
        switch hub.agents.phase {
        case .loading:
            Section("Agent 管理") {
                ForEach(0..<3, id: \.self) { index in
                    HStack(spacing: HubSpacing.s) {
                        Circle()
                            .fill(Color.hubSkeleton)
                            .frame(width: 22, height: 22)
                        HubSkeletonBlock(width: Self.skeletonWidths[index], height: 12)
                        Spacer()
                        HubSkeletonBlock(width: 56, height: 12)
                    }
                    .padding(.vertical, 4)
                    .hubShimmer()
                    .hubSkeletonAccessibility("正在讀取 Agent")
                    .accessibilityHidden(index > 0)
                }
            }
        case .failed(let error):
            Section {
                Label(error.presentation.title, systemImage: error.presentation.systemImage)
                    .foregroundStyle(.secondary)
                if let serverMessage = error.presentation.serverMessage {
                    Text("伺服器訊息：\(serverMessage)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if error.allowsManualRetry {
                    Button {
                        Task { await hub.refreshAgents() }
                    } label: {
                        Label("重試", systemImage: "arrow.clockwise")
                    }
                    .disabled(hub.agents.isLoading)
                    .accessibilityIdentifier("agentsRetryButton")
                }
                if error.offersSignInAgain {
                    Button("重新登入") {
                        Task { await session.signInAgain() }
                    }
                }
            } header: {
                Text("Agent 管理")
            } footer: {
                Text(error.presentation.message)
            }
        case .loaded(let response):
            Section {
                if response.agents.isEmpty {
                    Text("伺服器沒有回傳 Agent。")
                        .foregroundStyle(.secondary)
                }
                // 依品牌分組（Agent Registry）：同一個品牌的多個連線收在一列，展開才看到各自的權限、到期與啟用狀態。
                // 只是畫面分組：每個連線的 ID、權限、期限都不合併，管理時還是一個一個改。
                ForEach(AgentGroup.group(response.agents, id: \.id)) { group in
                    if group.members.count == 1, let agent = group.members.first {
                        NavigationLink(value: AgentRoute(id: agent.id)) {
                            ManagedAgentRow(agent: agent, response: response)
                        }
                        .accessibilityIdentifier("agentRow-\(agent.id)")
                    } else {
                        DisclosureGroup(isExpanded: expansion(for: group.id)) {
                            ForEach(group.members) { agent in
                                NavigationLink(value: AgentRoute(id: agent.id)) {
                                    ManagedAgentRow(agent: agent, response: response, showsConnection: true)
                                }
                                .accessibilityIdentifier("agentRow-\(agent.id)")
                            }
                        } label: {
                            // 識別碼放在 label：放在整個 DisclosureGroup 會蓋掉裡面每個連線自己的 agentRow-*。
                            AgentGroupRow(group: group)
                                .accessibilityIdentifier("agentGroup-\(group.id)")
                        }
                    }
                }
                NavigationLink(value: AgentAuditRoute(agentID: nil)) {
                    LabeledContent {
                        Text(response.audit.count.formatted())
                            .monospacedDigit()
                    } label: {
                        Label("異動紀錄", systemImage: "clock.arrow.circlepath")
                    }
                }
                .accessibilityIdentifier("auditLogLink")
                NavigationLink(value: MemoryAccessRoute.libraries) {
                    Label("記憶庫與權限", systemImage: "books.vertical")
                }
                .accessibilityIdentifier("memoryLibrariesLink")
            } header: {
                Text("Agent 管理")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let error = hub.agents.error {
                        Text("更新失敗：\(error.presentation.title)。下面是 \(hub.agents.fetchedAt.map { HubTime.relative($0) } ?? "先前") 讀到的資料。")
                            .foregroundStyle(.orange)
                    }
                    if response.skippedItemCount > 0 {
                        Text("有 \(response.skippedItemCount) 筆資料格式不符，沒有顯示。")
                    }
                    Text("哪些 Agent 能在 App 裡管理由伺服器決定（目前 \(response.manageableCount) 個）。「已啟用」是後端設定，不代表 Agent 正在線上。同一個品牌的多個連線（例如 Claude Chat、Claude Code、Duet）收在同一列，權限與期限仍各自分開。")
                }
            }
        }
    }
}

extension AgentManagementSection {
    private func expansion(for id: String) -> Binding<Bool> {
        Binding(
            get: { expandedGroups.contains(id) },
            set: { isExpanded in
                if isExpanded { expandedGroups.insert(id) } else { expandedGroups.remove(id) }
            }
        )
    }
}

/// 品牌分組的標題列：品牌標誌＋名稱、幾個連線、幾個有效。
/// 「有效」＝伺服器說已啟用、而且沒過期；舊的停用紀錄不影響有效的連線。
struct AgentGroupRow: View {
    let group: AgentGroup<ManagedAgent>

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let valid = group.members.filter { agent in
                agent.enabled == true && (agent.expiresAt.map { $0 > context.date } ?? true)
            }.count
            HStack(alignment: .center, spacing: HubSpacing.s) {
                VStack(alignment: .leading, spacing: 4) {
                    HubAgentLabel(group.identity.raw)
                    HStack(spacing: 6) {
                        Text("\(group.members.count.formatted()) 個連線")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if group.members.contains(where: \.identityScope.isSharedAccount) {
                            HubBadge(text: "含共用帳號", systemImage: "person.2", tint: .orange)
                        }
                    }
                }
                Spacer(minLength: HubSpacing.xs)
                Label(valid > 0 ? "\(valid.formatted()) 個有效" : "沒有有效連線",
                      systemImage: valid > 0 ? "checkmark.circle" : "pause.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(valid > 0 ? Color.green : Color.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// 列表的一列：名稱、權限模式、狀態、期限；不能管理的加鎖。
/// 在品牌分組裡（`showsConnection`）改顯示連線名稱（Claude Code、Duet…）和原始 ID。
struct ManagedAgentRow: View {
    let agent: ManagedAgent
    let response: AgentsResponse?
    var showsConnection = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let tone = AgentText.expiryTone(agent.expiresAt, now: context.date)
            HStack(alignment: .center, spacing: HubSpacing.s) {
                VStack(alignment: .leading, spacing: 4) {
                    if showsConnection {
                        let identity = AgentIdentity(agent.id, registeredName: agent.displayName)
                        Text(identity.client ?? (agent.id.lowercased() == identity.kind.rawValue ? "主要連線" : identity.displayName))
                            .font(.subheadline)
                        Text(agent.id)
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                            .textSelection(.enabled)
                    } else {
                        HubAgentLabel(agent.id)
                    }
                    HStack(spacing: 6) {
                        Text(AgentText.profile(agent.profile, in: response))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if agent.identityScope.isSharedAccount {
                            HubBadge(text: "共用帳號", systemImage: "person.2", tint: .orange)
                        }
                    }
                }
                Spacer(minLength: HubSpacing.xs)
                VStack(alignment: .trailing, spacing: 2) {
                    Label(AgentText.status(agent.enabled), systemImage: AgentText.statusImage(agent.enabled))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AgentText.statusTint(agent.enabled))
                    Text(AgentText.expiryShort(agent.expiresAt, now: context.date))
                        .font(.caption)
                        .foregroundStyle(AgentText.expiryTint(tone))
                }
                if !agent.manageable {
                    Image(systemName: "lock")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .accessibilityLabel("只能檢視")
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
