import SwiftUI
import HubKit

/// 設定頁的「Agent 管理」區：讀 `agents`，每個 Agent 進入管理畫面，最後是異動紀錄。
/// 能不能編輯完全照伺服器的 `manageable`，這裡不寫死任何 Agent。
struct AgentManagementSection: View {
    @Environment(HubStore.self) private var hub
    @Environment(SessionStore.self) private var session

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
                ForEach(response.agents) { agent in
                    NavigationLink(value: AgentRoute(id: agent.id)) {
                        ManagedAgentRow(agent: agent, response: response)
                    }
                    .accessibilityIdentifier("agentRow-\(agent.id)")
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
                    Text("哪些 Agent 能在 App 裡管理由伺服器決定（目前 \(response.manageableCount) 個）。「已啟用」是後端設定，不代表 Agent 正在線上。")
                }
            }
        }
    }
}

/// 列表的一列：名稱、權限模式、狀態、期限；不能管理的加鎖。
struct ManagedAgentRow: View {
    let agent: ManagedAgent
    let response: AgentsResponse?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let tone = AgentText.expiryTone(agent.expiresAt, now: context.date)
            HStack(alignment: .center, spacing: HubSpacing.s) {
                VStack(alignment: .leading, spacing: 4) {
                    HubAgentLabel(agent.id)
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
