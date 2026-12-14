import SwiftUI
import HubKit

/// 共用任務詳情：摘要、原始要求、期限、成果與繳交、完成／待辦、各 AI 的決定與時間軸、交接、工作區、資源。
/// 欄位沒有紀錄就寫「還沒有紀錄」，不推算進度。等待中的任務可以重新開放給 AI 認領。
struct CollaborationTaskDetailView: View {
    let route: TaskRoute

    @Environment(TaskCenterStore.self) private var store
    @Environment(HubStore.self) private var hub
    @Environment(\.openURL) private var openURL
    @State private var detail = Loadable<CollaborationTaskDetail>()
    @State private var confirmRequeue = false
    @State private var notice: HubNotice?
    @State private var selectedHandoff: TaskHandoff?
    @State private var selectedCheckpoint: CheckpointSelection?

    /// 打開的存檔點（sheet 用）。
    private struct CheckpointSelection: Identifiable {
        let checkpoint: TaskCheckpoint
        let history: [TaskCheckpoint]?
        let id = UUID()
    }

    var body: some View {
        ScrollView {
            switch detail.phase {
            case .loading:
                HubLoadingPlaceholder(text: "正在讀取任務")
            case .failed(let error):
                HubErrorState(error: error) { await load() }
                    .containerRelativeFrame(.vertical) { length, _ in length * 0.7 }
            case .loaded(let detail):
                content(detail)
            }
        }
        .background(Color.hubBackground)
        .navigationTitle(detail.value?.task.displayTitle ?? route.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: store.changeToken) { await load() }
        .safeAreaInset(edge: .bottom) { requeueBar }
        .confirmationDialog("重新開放給 AI 認領？", isPresented: $confirmRequeue, titleVisibility: .visible) {
            Button("重新開放") {
                Task { await requeue() }
            }
            .accessibilityIdentifier("confirmRequeueButton")
            Button("取消", role: .cancel) {}
        } message: {
            Text("任務會回到「待認領」（pending），任何 AI 都可以重新認領。已完成的工作、決定和時間軸都會保留。")
        }
        .hubNotice($notice)
        .sheet(item: $selectedHandoff) { handoff in
            NavigationStack {
                HandoffDetailView(handoff: handoff, currentCheckpoint: detail.value?.checkpoint)
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $selectedCheckpoint) { selection in
            NavigationStack {
                TaskCheckpointDetailView(checkpoint: selection.checkpoint, history: selection.history)
            }
            .presentationDetents([.medium, .large])
        }
    }

    // MARK: - 內容

    private func content(_ detail: CollaborationTaskDetail) -> some View {
        let task = detail.task
        let checkpoint = detail.checkpoint
        return VStack(alignment: .leading, spacing: HubSpacing.m) {
            if let error = self.detail.error {
                HubStaleBanner(title: error.presentation.title, detail: "顯示的是上次讀到的內容。", systemImage: error.presentation.systemImage) {
                    await load()
                }
            }
            header(detail)
            if checkpoint == nil || checkpoint?.isEmpty == true {
                Label("這個任務還沒有存檔點。AI 存檔後，這裡才會出現摘要、完成的工作、待辦與決定。", systemImage: "tray")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .hubCard()
            }
            textCard("任務摘要", systemImage: "text.alignleft", text: detail.summary)
            textCard("原始要求", systemImage: "quote.opening", text: task.request)
            outcomeCard(detail)
            checklistCard("已完成的工作", systemImage: "checkmark.circle", items: checkpoint?.completedSteps ?? [], done: true)
            checklistCard("待完成事項", systemImage: "circle.dashed", items: checkpoint?.nextSteps ?? [], done: false)
            decisionsCard(checkpoint?.decisions ?? [])
            TaskCheckpointCard(detail: detail) { selected in
                selectedCheckpoint = CheckpointSelection(checkpoint: selected, history: detail.checkpointHistory)
            }
            timelineCard(detail.timeline)
            handoffsCard(detail.handoffs)
            workspaceCard(detail.workspaceID)
            resourcesCard(checkpoint?.resources ?? [])
            if let fetchedAt = self.detail.fetchedAt {
                Text("這台 iPhone 取得於 \(HubTime.relative(fetchedAt))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, HubSpacing.m)
        .padding(.bottom, HubSpacing.l)
    }

    private func header(_ detail: CollaborationTaskDetail) -> some View {
        let task = detail.task
        return VStack(alignment: .leading, spacing: HubSpacing.s) {
            Text(task.displayTitle)
                .font(.title2.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("taskDetailTitle")
            HubFlowLayout(spacing: 6) {
                HubStatusLabel(status: task.status)
                if let category = detail.category {
                    HubBadge(text: category, systemImage: "folder")
                }
                if let revision = task.revision {
                    HubBadge(text: "版本 \(revision)", systemImage: "number")
                }
            }
            if let due = detail.dueAt {
                TaskDueLabel(due: due, overdue: !task.isFinished && due < .now)
            } else {
                Text("沒有截止日期")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                personRow("發現者", task.discoverer)
                personRow("目前負責", task.owner, empty: "未指派（待認領）")
                if let handoff = task.handoff, let to = handoff.toAgent ?? handoff.fromAgent {
                    HStack(spacing: HubSpacing.xs) {
                        Text("交接狀態")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(width: 72, alignment: .leading)
                        HubAgentLabel(to, style: .compact)
                        if let status = handoff.status {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let progress = task.progress {
                TaskProgressLine(progress: progress)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let updated = task.updatedAt {
                    Text("最後更新：\(HubTime.dateTime(updated))")
                }
                if let created = task.createdAt {
                    Text("建立：\(HubTime.dateTime(created))")
                }
                if let checkpoint = detail.checkpoint, let saved = checkpoint.savedAt {
                    Text(Self.savedLine(saved, agent: checkpoint.agent))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .hubCard()
    }

    static func savedLine(_ saved: Date, agent: String?) -> String {
        let time = HubTime.dateTime(saved)
        guard let agent else { return "最近存檔：\(time)" }
        return "最近存檔：\(time)（\(AgentIdentity(agent).displayName)）"
    }

    private func personRow(_ title: String, _ raw: String?, empty: String = "沒有紀錄") -> some View {
        HStack(spacing: HubSpacing.xs) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            if let raw {
                HubAgentLabel(raw, style: .compact)
            } else {
                Text(empty)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func textCard(_ title: String, systemImage: String, text: String?) -> some View {
        VStack(alignment: .leading, spacing: HubSpacing.xs) {
            HubSectionHeader(title, systemImage: systemImage)
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                MarkdownView(text)
            } else {
                emptyLine
            }
        }
        .hubCard()
    }

    /// 成果完成 vs 作業已繳交：兩件事分開。
    private func outcomeCard(_ detail: CollaborationTaskDetail) -> some View {
        let task = detail.task
        return VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("成果與繳交", systemImage: "flag.checkered")
            HStack(alignment: .top, spacing: HubSpacing.s) {
                outcomeTile(
                    title: "成果",
                    value: task.status.kind == .completed ? "已完成" : (task.isFinished ? task.status.label : "尚未完成"),
                    systemImage: task.status.kind == .completed ? "checkmark.seal.fill" : "hammer",
                    tint: task.status.kind == .completed ? .green : .secondary
                )
                outcomeTile(
                    title: "作業繳交",
                    value: detail.submission?.label ?? "沒有紀錄",
                    systemImage: detail.submission?.kind == .submitted ? "paperplane.fill" : "paperplane",
                    tint: detail.submission?.kind == .submitted ? .green : (detail.submission?.kind == .notSubmitted ? .orange : .secondary)
                )
            }
            Text("成果完成：AI 把工作做完了。作業已繳交：成果已經交出去（例如上傳或寄出）。兩者分開記錄，完成不代表已繳交。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .hubCard()
        .accessibilityIdentifier("taskOutcomeCard")
    }

    private func outcomeTile(title: String, value: String, systemImage: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(value)
                .font(.subheadline.weight(.semibold))
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(HubSpacing.s)
        .background(Color.hubInset, in: RoundedRectangle(cornerRadius: HubRadius.inner, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title)：\(value)")
    }

    private func checklistCard(_ title: String, systemImage: String, items: [TaskChecklistItem], done: Bool) -> some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader(title, systemImage: systemImage) {
                if !items.isEmpty {
                    Text("\(items.count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if items.isEmpty {
                emptyLine
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: HubSpacing.xs) {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(done ? Color.green : Color.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(MarkdownView.inline(item.text))
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                            metaLine(agent: item.agent, at: item.at)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(done ? "已完成" : "待完成")：\(MarkdownText.inline(item.text))")
                }
            }
        }
        .hubCard()
    }

    private func decisionsCard(_ decisions: [TaskDecision]) -> some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("決定", systemImage: "signpost.right")
            if decisions.isEmpty {
                emptyLine
            } else {
                ForEach(Array(decisions.enumerated()), id: \.offset) { index, decision in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(MarkdownView.inline(decision.text))
                            .font(.subheadline.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                        if let reason = decision.reason {
                            Text("原因：\(reason)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        metaLine(agent: decision.agent, at: decision.at)
                    }
                    if index < decisions.count - 1 {
                        Divider()
                    }
                }
            }
        }
        .hubCard()
    }

    private func timelineCard(_ entries: [TaskTimelineEntry]) -> some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("進度時間軸", systemImage: "clock")
            if entries.isEmpty {
                emptyLine
            } else {
                ForEach(entries) { entry in
                    HStack(alignment: .top, spacing: HubSpacing.s) {
                        VStack(spacing: 0) {
                            Circle()
                                .fill(entry.status?.tint ?? AgentIdentity(entry.agent).tint)
                                .frame(width: 9, height: 9)
                                .padding(.top, 5)
                            if entry.id != entries.last?.id {
                                Rectangle()
                                    .fill(Color.hubSeparator)
                                    .frame(width: 1.5)
                                    .frame(maxHeight: .infinity)
                            }
                        }
                        .frame(width: 12)
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: HubSpacing.xs) {
                                if let agent = entry.agent {
                                    HubAgentLabel(agent, style: .compact)
                                }
                                Spacer(minLength: 0)
                                Text(entry.at.map { HubTime.dateTime($0) } ?? "沒有時間紀錄")
                                    .font(.caption)
                                    .foregroundStyle(entry.at == nil ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.secondary)
                            }
                            Text(MarkdownView.inline(entry.text))
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                            if let status = entry.status {
                                HubStatusLabel(status: status)
                            }
                        }
                        .padding(.bottom, HubSpacing.s)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .hubCard()
        .accessibilityIdentifier("taskTimelineCard")
    }

    /// 交接：接力（舊的在前）＋每次交接（新的在前），點了看傳遞資料。
    private func handoffsCard(_ handoffs: [TaskHandoff]) -> some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("交接", systemImage: "arrow.triangle.swap") {
                if !handoffs.isEmpty {
                    Text("\(handoffs.count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if handoffs.isEmpty {
                emptyLine
            } else {
                let chain = HandoffRelay.chain(handoffs)
                if chain.count > 1 {
                    HandoffRelayView(chain: chain)
                }
                ForEach(handoffs) { handoff in
                    Button {
                        selectedHandoff = handoff
                    } label: {
                        HandoffRow(handoff: handoff)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("handoffRow-\(handoff.id)")
                    if handoff.id != handoffs.last?.id {
                        Divider()
                    }
                }
            }
        }
        .hubCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("taskHandoffsCard")
    }

    @ViewBuilder
    private func workspaceCard(_ workspaceID: String?) -> some View {
        VStack(alignment: .leading, spacing: HubSpacing.xs) {
            HubSectionHeader("相關工作區", systemImage: "folder")
            if let workspaceID {
                if let uuid = UUID(uuidString: workspaceID) {
                    let title = hub.overview.value?.workspaces.first(where: { $0.id == uuid })?.title
                    NavigationLink(value: WorkspaceRoute(id: uuid, title: title ?? "工作區")) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title ?? "打開工作區")
                                    .font(.body.weight(.medium))
                                if title == nil {
                                    Text(workspaceID)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("taskWorkspaceLink")
                } else {
                    Text(workspaceID)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            } else {
                emptyLine
            }
        }
        .hubCard()
    }

    private func resourcesCard(_ resources: [TaskResource]) -> some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("資源連結", systemImage: "link")
            if resources.isEmpty {
                emptyLine
            } else {
                ForEach(Array(resources.enumerated()), id: \.offset) { _, resource in
                    if let url = resource.url {
                        Button {
                            openURL(url)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(resource.title)
                                        .font(.subheadline.weight(.medium))
                                        .multilineTextAlignment(.leading)
                                    Text(url.host ?? url.absoluteString)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    if let note = resource.note {
                                        Text(note)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "arrow.up.forward.square")
                                    .accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(.borderless)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(resource.title)
                                .font(.subheadline)
                            if let note = resource.note {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .textSelection(.enabled)
                    }
                }
            }
        }
        .hubCard()
    }

    private var emptyLine: some View {
        Text("還沒有紀錄")
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func metaLine(agent: String?, at: Date?) -> some View {
        if agent != nil || at != nil {
            HStack(spacing: HubSpacing.xs) {
                if let agent {
                    HubAgentLabel(agent, style: .compact)
                }
                if let at {
                    Text(HubTime.dateTime(at))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - 重新開放

    @ViewBuilder
    private var requeueBar: some View {
        if let task = detail.value?.task, task.status.kind == .waiting {
            VStack(spacing: 6) {
                if task.isRequeueable {
                    Button {
                        confirmRequeue = true
                    } label: {
                        if store.isWriting {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else {
                            Label("重新開放給 AI 認領", systemImage: "arrow.uturn.backward.circle")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(store.isWriting)
                    .accessibilityIdentifier("requeueTaskButton")
                } else {
                    Text(task.revision == nil
                         ? "伺服器沒有提供版本號，無法安全地重新開放。"
                         : "伺服器標示這個任務目前不能重新開放。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, HubSpacing.m)
            .padding(.vertical, HubSpacing.xs)
        }
    }

    private func load() async {
        detail.isLoading = true
        do throws(HubAPIError) {
            detail.succeed(try await store.detail(id: route.id))
        } catch {
            if case .cancelled = error {
                detail.isLoading = false
                return
            }
            detail.fail(error)
        }
    }

    private func requeue() async {
        guard let task = detail.value?.task, task.isRequeueable, let revision = task.revision else { return }
        let outcome = await store.requeue(TaskRequeueRequest(taskID: task.id, expectedRevision: revision))
        notice = HubNotice.from(
            outcome,
            success: "已重新開放",
            successMessage: "任務回到「待認領」，AI 可以重新認領。",
            subject: "任務"
        )
    }
}
