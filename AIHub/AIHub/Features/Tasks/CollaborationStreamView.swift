import SwiftUI
import HubKit

/// 協作動態：最近更新的共用任務的時間軸與交接紀錄，新的在前，依日期分段。
/// AI 之間的訊息要等通訊中心開放 API；在那之前只顯示說明，不從任務推測訊息。
struct CollaborationStreamView: View {
    /// 顯示中才放導覽列的按鈕（任務頁四個分頁同時存在）。
    var isActive = true
    @Environment(TaskCenterStore.self) private var store
    @State private var model = CollaborationStreamModel()
    /// 展開的分組（同任務、同 Agent 連續的一般事件）。
    @State private var expandedGroups: Set<String> = []

    var body: some View {
        List {
            Section {
                MessagingUnavailableCard()
                    .listRowInsets(EdgeInsets(top: HubSpacing.xs, leading: HubSpacing.m, bottom: HubSpacing.xs, trailing: HubSpacing.m))
                if let error = model.error, model.fetchedAt != nil {
                    HubStaleBanner(title: error.presentation.title, detail: "下面是上次讀到的動態。", systemImage: error.presentation.systemImage) {
                        await model.load(store: store)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                if model.failedTaskCount > 0 {
                    Label(partialFailureText, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("streamPartialFailure")
                }
            }

            if !model.waitingTasks.isEmpty, model.agentFilter == nil {
                Section {
                    ForEach(model.waitingTasks.prefix(5)) { task in
                        NavigationLink(value: TaskRoute(id: task.id, title: task.displayTitle)) {
                            CompactTaskLine(task: task)
                        }
                    }
                } header: {
                    Label("等你確認・\(model.waitingTasks.count)", systemImage: "hand.raised")
                } footer: {
                    Text("在 AI Hub 等使用者處理的任務（已載入的 \(model.listedTaskCount.formatted()) 筆中）。")
                }
                .accessibilityIdentifier("streamNeedsUser")
            }

            ForEach(CollaborationStreamModel.sections(model.visibleEvents)) { section in
                Section {
                    // 同任務＋同 Agent 連續的一般事件收成一列，可以展開；不同 Agent 或重大事件（建立、交接、等待、完成、重新開放）一定各自一列。
                    ForEach(CollaborationStream.grouped(section.events)) { group in
                        NavigationLink(value: TaskRoute(id: group.lead.taskID, title: group.lead.taskTitle)) {
                            StreamEventRow(event: group.lead, groupedCount: group.events.count - 1)
                        }
                        .accessibilityIdentifier("streamEvent")
                        if group.isGroup {
                            if expandedGroups.contains(group.id) {
                                ForEach(group.events.dropFirst()) { event in
                                    NavigationLink(value: TaskRoute(id: event.taskID, title: event.taskTitle)) {
                                        StreamEventRow(event: event, isNested: true)
                                    }
                                    .accessibilityIdentifier("streamEventNested")
                                }
                            }
                            Button {
                                if expandedGroups.contains(group.id) {
                                    expandedGroups.remove(group.id)
                                } else {
                                    expandedGroups.insert(group.id)
                                }
                            } label: {
                                Label(expandedGroups.contains(group.id) ? "收起" : "展開另外 \((group.events.count - 1).formatted()) 筆",
                                      systemImage: expandedGroups.contains(group.id) ? "chevron.up" : "chevron.down")
                                    .font(.footnote.weight(.medium))
                            }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("streamGroupToggle")
                        }
                    }
                } header: {
                    if let day = section.day {
                        Text(day, format: .dateTime.month().day().weekday())
                    } else {
                        Text("沒有時間")
                    }
                }
            }

            if model.fetchedAt != nil {
                Section {
                    EmptyView()
                } footer: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("只讀最近更新的 \(model.readTaskCount.formatted()) 個任務的時間軸與交接紀錄（最多 \(CollaborationStreamModel.detailLimit) 個）。")
                        if let fetchedAt = model.fetchedAt {
                            HubTimestampText(fetchedAt, prefix: "取得於 ")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay { overlay }
        .refreshable { await model.load(store: store) }
        .toolbar {
            if isActive {
                ToolbarItem(placement: .topBarTrailing) {
                    agentMenu
                }
            }
        }
        .task(id: store.changeToken) {
            if model.isCurrent(token: store.changeToken) { return }
            await model.load(store: store)
        }
        .hubAnimation(value: model.agentFilter)
        .hubAnimation(.snappy(duration: 0.24), value: expandedGroups)
        .sensoryFeedback(.selection, trigger: model.agentFilter)
        .accessibilityIdentifier("collaborationStream")
    }

    private var partialFailureText: String {
        var text = "有 \(model.failedTaskCount.formatted()) 個任務的時間軸沒讀到"
        if let reason = model.partialError?.presentation.title {
            text += "（\(reason)）"
        }
        return text + "，動態可能不完整。"
    }

    private var agentMenu: some View {
        Menu {
            Picker("Agent", selection: $model.agentFilter) {
                Text("全部 Agent").tag(String?.none)
                ForEach(model.agents, id: \.self) { name in
                    Text(name).tag(String?.some(name))
                }
            }
        } label: {
            Image(systemName: model.agentFilter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .disabled(model.agents.isEmpty)
        .accessibilityLabel(model.agentFilter.map { "篩選 Agent：\($0)" } ?? "篩選 Agent")
        .accessibilityIdentifier("streamAgentFilter")
    }

    @ViewBuilder
    private var overlay: some View {
        if model.visibleEvents.isEmpty {
            if let error = model.error, model.fetchedAt == nil {
                HubErrorState(error: error) { await model.load(store: store) }
            } else if model.fetchedAt == nil {
                ProgressView("正在讀取任務時間軸")
            } else if model.agentFilter != nil {
                HubEmptyState(title: "沒有這個 Agent 的動態", systemImage: "person.crop.circle.badge.questionmark", message: "換一個 Agent 或顯示全部。")
            } else if model.waitingTasks.isEmpty {
                HubEmptyState(title: "還沒有動態", systemImage: "waveform.path", message: "最近的共用任務沒有記錄時間軸或交接。")
            }
        }
    }
}

/// 通訊中心尚未開放：說明這裡為什麼沒有訊息。
private struct MessagingUnavailableCard: View {
    var body: some View {
        HStack(alignment: .top, spacing: HubSpacing.s) {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("AI 之間的訊息尚未開放")
                    .font(.subheadline.weight(.semibold))
                Text("通訊中心的 API 還沒開放，這裡不顯示訊息。下面是共用任務時間軸與交接紀錄裡已記錄的事件。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("messagingUnavailable")
    }
}

/// 一筆動態（精簡列）：標誌＋名稱（→ 接手者）、時間、事件・版本、摘要、關聯任務。
/// 同一列不重複狀態文字（事件種類已經說了）；狀態只在「狀態變更」事件當輔助。
private struct StreamEventRow: View {
    let event: StreamEvent
    var groupedCount = 0
    var isNested = false

    var body: some View {
        HStack(alignment: .top, spacing: HubSpacing.s) {
            Image(systemName: event.kind.systemImage)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(event.kind.tint)
                .frame(width: 24, height: 24)
                .background(event.kind.tint.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if !isNested, let agent = event.agent {
                        HubAgentLabel(agent, style: .compact)
                    }
                    if let target = event.target {
                        Image(systemName: "arrow.forward")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .flipsForRightToLeftLayoutDirection(true)
                            .accessibilityLabel("交給")
                        HubAgentLabel(target, style: .compact)
                    }
                    Spacer(minLength: 0)
                    HubTimestampText(event.at)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(eventLine)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(event.kind.tint)
                if event.summaryChanged == false {
                    Text(event.text)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Text(event.text)
                        .font(.subheadline)
                        .lineLimit(isNested ? 2 : 3)
                }
                if !isNested {
                    Text(event.taskTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 1)
        .padding(.leading, isNested ? HubSpacing.l : 0)
        .accessibilityElement(children: .combine)
        .accessibilityHint(groupedCount > 0 ? "另有 \(groupedCount) 筆同一位 Agent 的更新" : "")
    }

    /// 「交接・第 6 版・時間軸」「等待中（等待使用者確認）」。
    private var eventLine: String {
        var parts: [String] = []
        if event.kind == .waiting {
            parts.append(event.waitingReason?.label ?? "等待中")
        } else if event.kind == .status, let status = event.status {
            parts.append("狀態改為「\(status.label)」")
        } else {
            parts.append(event.kind.label)
        }
        if let revision = event.revision {
            parts.append("第 \(revision.formatted()) 版")
        }
        if event.kind == .handoff, event.source == .timeline {
            parts.append("來源：時間軸")
        }
        return parts.joined(separator: "・")
    }
}
