import SwiftUI
import HubKit

/// 送出後的結果提示。
enum AgentNotice: Equatable {
    /// 伺服器接受了。`reloaded`：重新讀取有沒有成功（失敗時畫面可能還是舊的）。
    case saved(reloaded: Bool)
    /// 409：沒有覆蓋，已載入最新設定；列出使用者剛才想改的。
    case conflict(attempted: [AgentDraftChange])
    /// 失敗。`uncertain`：可能已經套用，已重新讀取。
    case failed(HubAPIError, uncertain: Bool)
}

/// 單一 Agent 的管理畫面。`manageable` 才顯示編輯；寫入前確認、成功後重新讀取、409 重新載入不覆蓋。
struct AgentManageView: View {
    let agentID: String

    @Environment(HubStore.self) private var hub
    @State private var draft: AgentDraft?
    @State private var notice: AgentNotice?
    @State private var pending: PendingSave?

    private struct PendingSave: Identifiable {
        let id = UUID()
        let update: AgentUpdate
        let changes: [AgentDraftChange]

        /// 包含「暫停」時，確認鍵用破壞性樣式。
        var pauses: Bool {
            changes.contains { change in
                if case .enabled(_, false) = change { return true }
                return false
            }
        }
    }

    private var response: AgentsResponse? { hub.agents.value }
    private var agent: ManagedAgent? { response?.agent(id: agentID) }
    private var isSaving: Bool { hub.savingAgentID == agentID }

    var body: some View {
        Group {
            if let agent, let response {
                content(agent: agent, response: response)
            } else {
                switch hub.agents.phase {
                case .loading:
                    HubLoadingPlaceholder(text: "正在讀取 Agent")
                case .failed(let error):
                    HubErrorState(error: error) { await hub.refreshAgents() }
                case .loaded:
                    HubEmptyState(
                        title: "找不到這個 Agent",
                        systemImage: "questionmark.circle",
                        message: "重新讀取後，伺服器的清單裡已經沒有這個 Agent。"
                    )
                }
            }
        }
        .background(Color.hubBackground)
        .navigationTitle(AgentIdentity(agentID).displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HubRefreshButton(scope: .agents)
            }
        }
        .task { await hub.refreshAgentsIfStale() }
        .onAppear { syncDraft(with: agent) }
        .onChange(of: agent) { _, newValue in
            syncDraft(with: newValue)
        }
        .alert(
            "要套用這些變更嗎？",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { pending in
            Button("套用", role: pending.pauses ? .destructive : nil) {
                Task { await save(pending) }
            }
            .accessibilityIdentifier("confirmAgentSave")
            Button("取消", role: .cancel) {}
        } message: { pending in
            Text(confirmationMessage(pending))
        }
        .sensoryFeedback(trigger: notice) { _, new in
            switch new {
            case .saved?: return .success
            case .conflict?: return .warning
            case .failed?: return .error
            case nil: return nil
            }
        }
    }

    // MARK: - 內容

    @ViewBuilder
    private func content(agent: ManagedAgent, response: AgentsResponse) -> some View {
        List {
            identitySection(agent)
            switch agent.editability {
            case .editable:
                if let draft {
                    editSections(agent: agent, response: response, draft: draft)
                }
            case .notManageable:
                readOnlySection(agent, response: response, reason: "伺服器標示這個 Agent 不能在 App 裡管理，所以只能檢視。")
            case .missingFields(let fields):
                readOnlySection(agent, response: response, reason: "伺服器沒有回傳 \(fields.joined(separator: "、"))。為了避免覆蓋其他地方的修改，App 不提供編輯。")
            }
            Section {
                NavigationLink(value: MemoryAccessRoute.agent(agent.id)) {
                    Label("記憶庫權限", systemImage: "books.vertical")
                }
                .accessibilityIdentifier("agentMemoryAccessLink")
            } footer: {
                Text("設定這個 AI 可以讀取或修改哪些記憶庫，跟上面的權限模式分開管理。")
            }
            connectionSection(agent)
            capabilitiesSection(agent)
            auditSection(agent, response: response)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await hub.refreshAgents() }
        .safeAreaInset(edge: .bottom) {
            // 結果提示和儲存列都在底部：就在剛才按「儲存」的地方，不用捲回最上面找。
            VStack(spacing: HubSpacing.xs) {
                if let notice {
                    AgentNoticeView(notice: notice, response: response) {
                        self.notice = nil
                    }
                    .padding(HubSpacing.s)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: HubRadius.card, style: .continuous))
                    .padding(.horizontal, HubSpacing.m)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if agent.editability.isEditable, let draft, draft.hasChanges {
                    saveBar(agent: agent, draft: draft)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .hubAnimation(value: draft?.hasChanges)
        .hubAnimation(value: notice)
    }

    private func identitySection(_ agent: ManagedAgent) -> some View {
        Section {
            HStack(spacing: HubSpacing.s) {
                HubAgentLabel(agent.id)
                Spacer()
                Label(AgentText.status(agent.enabled), systemImage: AgentText.statusImage(agent.enabled))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AgentText.statusTint(agent.enabled))
                    .accessibilityIdentifier("agentStatus")
            }
            LabeledContent("身分範圍") {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(agent.identityScope.label)
                        .foregroundStyle(agent.identityScope.isSharedAccount ? Color.orange : Color.secondary)
                    Text(agent.identityScope.rawLabel)
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                }
            }
            LabeledContent("管理") {
                Label(agent.manageable ? "可在 App 裡管理" : "只能檢視", systemImage: agent.manageable ? "slider.horizontal.3" : "lock")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            if agent.identityScope.isSharedAccount {
                Text("這個 Agent 使用共用帳號：它的授權不等於你的私人工作區授權。")
            }
        }
    }

    // MARK: - 編輯

    @ViewBuilder
    private func editSections(agent: ManagedAgent, response: AgentsResponse, draft: AgentDraft) -> some View {
        Section {
            Toggle(isOn: enabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("啟用")
                    Text(draft.enabled ? "後端設定為啟用" : "後端設定為暫停")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("agentEnabledToggle")
        } header: {
            Text("狀態")
        } footer: {
            Text("暫停會把後端設定改成停用；權限模式和期限都保留，之後可以再啟用。")
        }
        .disabled(isSaving)

        Section {
            ForEach(response.profileOptions(including: agent.profile)) { profile in
                ProfileOptionRow(
                    profile: profile,
                    isSelected: draft.profile == profile.id,
                    isCurrent: agent.profile == profile.id
                ) {
                    self.draft?.profile = profile.id
                }
            }
        } header: {
            Text("權限模式")
        } footer: {
            if draft.profile == nil {
                Text("伺服器沒有回傳目前的權限模式，請選一個。")
            } else if response.usesDocumentedProfiles {
                Text("伺服器沒有回傳模式清單，這裡列的是 API 文件的四種模式。")
            } else {
                Text("選項由伺服器提供。")
            }
        }
        .disabled(isSaving)

        Section {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                LabeledContent("目前到期") {
                    Text(AgentText.expiryFull(agent.expiresAt, now: context.date))
                        .foregroundStyle(AgentText.expiryTint(AgentText.expiryTone(agent.expiresAt, now: context.date)))
                        .multilineTextAlignment(.trailing)
                }
            }
            Toggle("延長期限", isOn: renewEnabledBinding(range: response.renewDaysRange))
                .accessibilityIdentifier("renewToggle")
            if let days = draft.renewDays {
                Stepper(value: renewDaysBinding(range: response.renewDaysRange), in: response.renewDaysRange) {
                    LabeledContent("延長") {
                        Text("\(days) 天")
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(days)))
                    }
                }
                .accessibilityIdentifier("renewStepper")
                RenewQuickPicks(range: response.renewDaysRange, selected: days) { value in
                    self.draft?.renewDays = value
                }
            }
        } header: {
            Text("期限")
        } footer: {
            Text("只有打開「延長期限」才會送出天數，可以選 \(response.renewDaysRange.lowerBound)–\(response.renewDaysRange.upperBound) 天。新的到期時間以送出後重新讀取的結果為準；時間為台北時間。")
        }
        .disabled(isSaving)
    }

    private func readOnlySection(_ agent: ManagedAgent, response: AgentsResponse, reason: String) -> some View {
        Section {
            LabeledContent("權限模式") {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(AgentText.profile(agent.profile, in: response))
                    if let profile = agent.profile {
                        Text(profile)
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                LabeledContent("到期") {
                    Text(AgentText.expiryFull(agent.expiresAt, now: context.date))
                        .foregroundStyle(AgentText.expiryTint(AgentText.expiryTone(agent.expiresAt, now: context.date)))
                        .multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text("設定")
        } footer: {
            Label(reason, systemImage: "lock")
                .accessibilityIdentifier("readOnlyReason")
        }
    }

    private func connectionSection(_ agent: ManagedAgent) -> some View {
        Section("連線與憑證") {
            LabeledContent("憑證類型") {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(AgentCredential.label(for: agent.credentialType))
                    if let raw = agent.credentialType, AgentCredential.label(for: raw) != raw {
                        Text(raw)
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            LabeledContent("綁定", value: agent.bindingEnabled.map { $0 ? "已開啟" : "已關閉" } ?? "—")
            LabeledContent("有效連線", value: agent.validSessions.map { "\($0.formatted()) 個" } ?? "—")
            LabeledContent("最後心跳", value: agent.lastSeen.map { HubTime.dateTime($0) } ?? "尚無心跳紀錄")
            LabeledContent("設定版本") {
                Text(agent.configVersion?.displayText ?? "—")
                    .font(.body.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
    }

    private func capabilitiesSection(_ agent: ManagedAgent) -> some View {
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
            Text("目前生效的 capability 由伺服器依權限模式決定。")
        }
    }

    @ViewBuilder
    private func auditSection(_ agent: ManagedAgent, response: AgentsResponse) -> some View {
        let entries = response.audit(for: agent.id)
        Section {
            if entries.isEmpty {
                Text("伺服器沒有這個 Agent 的異動紀錄。")
                    .foregroundStyle(.secondary)
            }
            ForEach(entries.prefix(3)) { entry in
                AgentAuditRow(entry: entry, response: response, showsAgent: false, timeStyle: .relative)
            }
            if entries.count > 3 {
                NavigationLink(value: AgentAuditRoute(agentID: agent.id)) {
                    Text("全部 \(entries.count.formatted()) 筆")
                }
            }
        } header: {
            Text("最近異動")
        }
    }

    // MARK: - 儲存

    private func saveBar(agent: ManagedAgent, draft: AgentDraft) -> some View {
        let outdated = !draft.isBased(on: agent)
        let update = draft.makeUpdate()
        return VStack(spacing: HubSpacing.xs) {
            if outdated {
                Text("伺服器上的設定剛剛更新過。送出會被拒絕（不會覆蓋），可以先「放棄」再重新調整。")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            } else if draft.profile == nil {
                Text("請先選擇權限模式。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: HubSpacing.s) {
                Button("放棄") {
                    self.draft = AgentDraft(agent: agent)
                }
                .buttonStyle(.glass)
                .disabled(isSaving)
                .accessibilityIdentifier("discardAgentChanges")

                Button {
                    if let update {
                        pending = PendingSave(update: update, changes: draft.changes)
                    }
                } label: {
                    Group {
                        if isSaving {
                            ProgressView()
                                .accessibilityLabel("正在送出")
                        } else {
                            Text("儲存 \(draft.changes.count) 項變更")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .disabled(isSaving || update == nil)
                .accessibilityIdentifier("saveAgentButton")
            }
            .controlSize(.large)
        }
        .padding(.horizontal, HubSpacing.m)
        .padding(.bottom, HubSpacing.xs)
    }

    private func confirmationMessage(_ pending: PendingSave) -> String {
        let lines = pending.changes.map { "• " + AgentText.line($0, in: response) }
        return ([AgentIdentity(agentID).displayName] + lines + ["", "送出後會重新讀取伺服器上的最新設定。"]).joined(separator: "\n")
    }

    private func save(_ pending: PendingSave) async {
        notice = nil
        let outcome = await hub.saveAgent(pending.update)
        let fresh = hub.agents.value?.agent(id: agentID)
        switch outcome {
        case .saved:
            notice = .saved(reloaded: hub.agents.error == nil)
            resetDraft(to: fresh)
        case .conflict:
            notice = .conflict(attempted: pending.changes)
            resetDraft(to: fresh)
        case .failed(let error, let uncertain):
            notice = .failed(error, uncertain: uncertain)
            // 結果不確定時已經重新讀取：草稿改回伺服器的設定，避免拿舊版本再送一次。
            if uncertain { resetDraft(to: fresh) }
        case .abandoned:
            break
        }
    }

    private func resetDraft(to agent: ManagedAgent?) {
        guard let agent, agent.editability.isEditable else {
            draft = nil
            return
        }
        draft = AgentDraft(agent: agent)
    }

    /// 伺服器資料變了：使用者還沒改東西就跟著換；有改的話保留（送出時版本不符會 409，不會覆蓋）。
    private func syncDraft(with agent: ManagedAgent?) {
        guard let agent, agent.editability.isEditable else {
            draft = nil
            return
        }
        if let draft, draft.agentID == agent.id, draft.hasChanges || draft.isBased(on: agent) {
            return
        }
        draft = AgentDraft(agent: agent)
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { draft?.enabled ?? false },
            set: { draft?.enabled = $0 }
        )
    }

    private func renewEnabledBinding(range: ClosedRange<Int>) -> Binding<Bool> {
        Binding(
            get: { draft?.renewDays != nil },
            set: { isOn in
                // 預設延長到伺服器允許的上限；使用者可以再調。
                draft?.renewDays = isOn ? range.upperBound : nil
            }
        )
    }

    private func renewDaysBinding(range: ClosedRange<Int>) -> Binding<Int> {
        Binding(
            get: { draft?.renewDays ?? range.upperBound },
            set: { draft?.renewDays = min(max($0, range.lowerBound), range.upperBound) }
        )
    }
}

/// 一個權限模式選項。
private struct ProfileOptionRow: View {
    let profile: AgentProfile
    let isSelected: Bool
    let isCurrent: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(alignment: .top, spacing: HubSpacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(profile.label)
                            .foregroundStyle(.primary)
                        if isCurrent {
                            HubBadge(text: "目前")
                        }
                    }
                    Text(profile.id)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    if let detail = profile.detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !profile.capabilities.isEmpty {
                        Text(profile.capabilities.map(AgentCapability.label(for:)).joined(separator: "、"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: HubSpacing.xs)
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .sensoryFeedback(.selection, trigger: isSelected) { _, new in new }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(isCurrent ? "目前的權限模式" : "")
        .accessibilityIdentifier("profile-\(profile.id)")
    }
}

/// 期限的快捷天數（7、30、上限）。
private struct RenewQuickPicks: View {
    let range: ClosedRange<Int>
    let selected: Int
    let pick: (Int) -> Void

    private var choices: [Int] {
        var values: [Int] = []
        for value in [7, 30, range.upperBound] where range.contains(value) && !values.contains(value) {
            values.append(value)
        }
        return values
    }

    var body: some View {
        HStack(spacing: HubSpacing.xs) {
            ForEach(choices, id: \.self) { days in
                Button("\(days) 天") { pick(days) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(days == selected ? Color.accentColor : Color.secondary)
                    .accessibilityAddTraits(days == selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }
}

/// 送出結果：成功、版本衝突、失敗（含結果不確定）。
private struct AgentNoticeView: View {
    let notice: AgentNotice
    let response: AgentsResponse?
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: HubSpacing.s) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if case .conflict(let attempted) = notice, !attempted.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("你剛才想改的：")
                        ForEach(attempted, id: \.self) { change in
                            Text("• " + AgentText.line(change, in: response))
                        }
                    }
                    .font(.footnote)
                }
                if case .failed(let error, _) = notice, let serverMessage = error.presentation.serverMessage {
                    Text("伺服器訊息：\(serverMessage)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("關閉提示")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agentNotice")
    }

    private var icon: String {
        switch notice {
        case .saved(let reloaded): return reloaded ? "checkmark.circle.fill" : "checkmark.circle"
        case .conflict: return "arrow.triangle.2.circlepath"
        case .failed(let error, _): return error.presentation.systemImage
        }
    }

    private var tint: Color {
        switch notice {
        case .saved: return .green
        case .conflict: return .orange
        case .failed: return .red
        }
    }

    private var title: String {
        switch notice {
        case .saved(let reloaded): return reloaded ? "已更新" : "已更新，但重新讀取失敗"
        case .conflict: return "設定已被其他地方更新"
        case .failed(let error, let uncertain): return uncertain ? "無法確定有沒有套用" : error.presentation.title
        }
    }

    private var message: String {
        switch notice {
        case .saved(let reloaded):
            return reloaded
                ? "伺服器已接受變更，下面是重新讀取後的最新設定。"
                : "伺服器已接受變更，但重新讀取失敗，畫面可能還是舊的設定。請按右上角的更新。"
        case .conflict:
            return "你的變更沒有送出，也沒有覆蓋。已載入伺服器上最新的設定，請確認後再改一次。"
        case .failed(let error, let uncertain):
            if uncertain {
                return "\(error.presentation.title)。變更可能已經套用，也可能沒有；App 沒有自動重送，已重新讀取，請以下面目前的設定為準。"
            }
            return error.presentation.message + " 變更沒有套用。"
        }
    }
}
