import SwiftUI
import HubKit

/// 設定：帳號與登出、延續偏好（唯讀）、Agent 權限、限時測試授權、連線狀態。
struct SettingsView: View {
    @Environment(SessionStore.self) private var session
    @Environment(HubStore.self) private var hub
    @Environment(\.hubConfiguration) private var configuration
    @Environment(\.isUsingFixtures) private var isUsingFixtures
    @Environment(BackendSettings.self) private var backend
    @Environment(ConnectivityMonitor.self) private var connectivity
    @State private var confirmingSignOut = false

    private static let skeletonLabelWidths: [CGFloat] = [120, 96, 140]
    private static let skeletonValueWidths: [CGFloat] = [64, 80, 48]

    var body: some View {
        List {
            accountSection
            if case .loaded(let overview) = hub.overview.phase {
                preferencesSection(overview.preferences)
                agentsSection(overview.agents)
                grantsSection(overview.testGrants)
            } else if case .failed(let error) = hub.overview.phase {
                Section {
                    Label(error.presentation.title, systemImage: error.presentation.systemImage)
                        .foregroundStyle(.secondary)
                    if error.allowsManualRetry {
                        Button {
                            Task { await hub.refreshOverview() }
                        } label: {
                            Label("重試", systemImage: "arrow.clockwise")
                        }
                        .disabled(hub.overview.isLoading)
                    }
                    if error.offersSignInAgain {
                        Button("重新登入") {
                            Task { await session.signInAgain() }
                        }
                    }
                } header: {
                    Text("偏好與權限")
                } footer: {
                    Text(error.presentation.message)
                }
            } else {
                Section("偏好與權限") {
                    ForEach(0..<3, id: \.self) { index in
                        HStack {
                            HubSkeletonBlock(width: Self.skeletonLabelWidths[index], height: 12)
                            Spacer()
                            HubSkeletonBlock(width: Self.skeletonValueWidths[index], height: 12)
                        }
                        .padding(.vertical, 4)
                        .hubShimmer()
                        .hubSkeletonAccessibility("正在讀取偏好與權限")
                        .accessibilityHidden(index > 0)
                    }
                }
            }
            connectionSection
            aboutSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("設定")
        .refreshable { await hub.refreshOverview() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HubRefreshButton()
            }
        }
        .confirmationDialog("要登出嗎？", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("登出", role: .destructive) {
                Task { await session.signOut() }
            }
        } message: {
            Text("會清除這台 iPhone 上的登入狀態與暫存資料。")
        }
    }

    // MARK: - 帳號

    private var accountSection: some View {
        Section {
            if let account = session.account {
                LabeledContent("帳號", value: account.maskedEmail)
                LabeledContent("使用者 ID", value: account.shortUserID)
                    .monospacedDigit()
            }
            Button(role: .destructive) {
                confirmingSignOut = true
            } label: {
                Label("登出", systemImage: "rectangle.portrait.and.arrow.right")
            }
        } header: {
            Text("帳號")
        } footer: {
            Text("這是個人管理帳號，不是 AI Agent 的身分。")
        }
    }

    // MARK: - 偏好

    @ViewBuilder
    private func preferencesSection(_ preferences: ContinuityPreferences?) -> some View {
        Section {
            if let preferences, !preferences.items.isEmpty {
                ForEach(preferences.items) { item in
                    PreferenceRow(item: item)
                }
            } else {
                Text("還沒有設定延續偏好。")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("延續偏好")
        } footer: {
            if let revision = preferences?.revision {
                Text("偏好版本 \(revision)。這個版本只能檢視，不能修改。")
            } else {
                Text("這個版本只能檢視，不能修改。")
            }
        }
    }

    // MARK: - Agent

    @ViewBuilder
    private func agentsSection(_ agents: [HubAgent]) -> some View {
        Section {
            if agents.isEmpty {
                Text("伺服器沒有回傳 Agent 清單。")
                    .foregroundStyle(.secondary)
            }
            ForEach(agents) { agent in
                NavigationLink {
                    AgentDetailView(agent: agent)
                } label: {
                    AgentStatusRow(agent: agent)
                }
            }
        } header: {
            Text("Agent 權限")
        } footer: {
            Text("「已啟用」是後端設定，不代表 Agent 正在線上。這裡只能檢視，不會替你修改任何 Agent 權限。")
        }
    }

    // MARK: - 限時測試授權

    @ViewBuilder
    private func grantsSection(_ grants: [TestGrant]) -> some View {
        Section {
            if grants.isEmpty {
                Text("沒有限時測試授權。")
                    .foregroundStyle(.secondary)
            }
            ForEach(grants) { grant in
                TestGrantRow(grant: grant)
            }
        } header: {
            Text("限時測試授權")
        } footer: {
            Text("限時授權只限指定的測試工作區，不是正式的私人工作區權限；版本號是授權基準，不代表其他版本都能讀寫。時間為台北時間。")
        }
    }

    // MARK: - 連線

    private var connectionSection: some View {
        Section {
            if let host = configuration.projectURL?.host() {
                LabeledContent("專案") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(host)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(backend.source == .app ? "在 App 裡輸入" : "這個版本內建")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                LabeledContent("後端設定") {
                    statusText("未設定", ok: false)
                }
            }
            LabeledContent {
                VStack(alignment: .trailing, spacing: 2) {
                    apiStatus
                    Text(configuration.nativeFunctionName)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            } label: {
                Text("管理 API")
            }
            .accessibilityIdentifier("apiStatusRow")
            if let fetchedAt = hub.overview.fetchedAt {
                LabeledContent("上次更新", value: HubTime.relative(fetchedAt))
            }
            if let captured = hub.overview.value?.capturedAt {
                LabeledContent("伺服器資料時間", value: HubTime.dateTime(captured))
            }
        } header: {
            Text("連線狀態")
        } footer: {
            Text("App 只呼叫唯讀的 overview／workspace；記憶正文與管理寫入還沒開放。不使用 Agent token、不偽造網頁來源，也不會在背景保存任何聊天。要換專案請先登出，在登入頁下方修改。")
        }
    }

    /// 管理 API 的實際狀態：看最近一次請求的結果，不是看設定有沒有填。
    @ViewBuilder
    private var apiStatus: some View {
        switch configuration.apiStatus {
        case .notConfigured:
            statusText("未設定", ok: false)
        case .webOnlyEndpoint:
            statusText("設定錯誤", ok: false)
        case .ready:
            if isUsingFixtures {
                statusText("虛構資料（UI 測試）", ok: false)
            } else if !connectivity.isOnline {
                statusText("目前離線", ok: false)
            } else if hub.overview.isLoading {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("連線中…")
                        .foregroundStyle(.secondary)
                }
            } else if let error = hub.overview.error {
                statusText(error.presentation.title, ok: false)
            } else if hub.overview.value != nil {
                statusText("已連線", ok: true)
            } else {
                statusText("尚未連線", ok: false)
            }
        }
    }

    private func statusText(_ text: String, ok: Bool) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle" : "exclamationmark.circle")
            .foregroundStyle(ok ? Color.green : Color.orange)
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("版本", value: AppInfo.version)
            Label("切到背景時會遮蔽畫面", systemImage: "eye.slash")
                .foregroundStyle(.secondary)
        } header: {
            Text("關於")
        }
    }
}

private struct PreferenceRow: View {
    let item: ContinuityPreferences.Item

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent {
                Text(item.value)
                    .multilineTextAlignment(.trailing)
            } label: {
                Text(item.title)
                    .font(item.isKnown ? .body : .body.monospaced())
            }
            if let detail = item.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TestGrantRow: View {
    let grant: TestGrant

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let effective = grant.isEffective(at: context.date)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    HubAgentLabel(grant.agent)
                    Spacer()
                    Label(effective ? "有效" : "已失效", systemImage: effective ? "clock" : "clock.badge.xmark")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(effective ? Color.accentColor : Color.secondary)
                }
                Text(grant.title.isEmpty ? "（未命名工作區）" : grant.title)
                    .font(.subheadline.weight(.medium))
                if let revision = grant.revision {
                    Text("以第 \(revision) 版為授權基準")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(grant.expiresAt.map { "到期：\(HubTime.taipeiDateTime($0))（台北時間）" } ?? "沒有到期時間")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if grant.active, !effective {
                    Text("伺服器仍標示啟用，但已超過到期時間。")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// 單一 Agent：啟用狀態、身分範圍、最後心跳、capabilities。
struct AgentDetailView: View {
    let agent: HubAgent

    var body: some View {
        List {
            Section {
                HStack {
                    HubAgentLabel(agent.id)
                    Spacer()
                }
                LabeledContent("後端狀態", value: agent.enabled ? "已啟用" : "已停用")
                LabeledContent("身分範圍") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(agent.identityScope.label)
                            .foregroundStyle(agent.identityScope.isSharedAccount ? Color.orange : Color.secondary)
                        Text(agent.identityScope.rawLabel)
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }
                LabeledContent("最後心跳", value: agent.lastSeen.map(HubTime.dateTime) ?? "尚無心跳紀錄")
            } footer: {
                if agent.identityScope.isSharedAccount {
                    Text("這個 Agent 使用共用帳號：它的授權不等於你的私人工作區授權。")
                }
            }
            Section {
                if agent.capabilities.isEmpty {
                    Text("沒有列出 capability。")
                        .foregroundStyle(.secondary)
                }
                ForEach(agent.capabilities, id: \.self) { capability in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AgentCapability.label(for: capability))
                        Text(capability)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Capabilities")
            } footer: {
                Text("只能檢視。撤銷或調整權限屬於之後的階段，需要另外核准。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(AgentIdentity(agent.id).displayName)
        .navigationBarTitleDisplayMode(.inline)
    }
}
