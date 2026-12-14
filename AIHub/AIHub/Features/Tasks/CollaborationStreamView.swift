import SwiftUI
import HubKit

/// 協作動態：最近更新的共用任務的時間軸與交接紀錄，新的在前，依日期分段。
/// AI 之間的訊息要等通訊中心開放 API；在那之前只顯示說明，不從任務推測訊息。
struct CollaborationStreamView: View {
    @Environment(TaskCenterStore.self) private var store
    @State private var model = CollaborationStreamModel()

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
                    ForEach(section.events) { event in
                        NavigationLink(value: TaskRoute(id: event.taskID, title: event.taskTitle)) {
                            StreamEventRow(event: event)
                        }
                        .accessibilityIdentifier("streamEvent")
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
                            Text("取得於 \(HubTime.relative(fetchedAt))")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay { overlay }
        .refreshable { await model.load(store: store) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                agentMenu
            }
        }
        .task(id: store.changeToken) {
            if model.isCurrent(token: store.changeToken) { return }
            await model.load(store: store)
        }
        .hubAnimation(value: model.agentFilter)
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

/// 一筆動態：誰（→ 交給誰）、做了什麼、哪個任務、什麼時候。
private struct StreamEventRow: View {
    let event: StreamEvent

    var body: some View {
        HStack(alignment: .top, spacing: HubSpacing.s) {
            Image(systemName: event.kind.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    if let agent = event.agent {
                        HubAgentLabel(agent, style: .compact)
                    }
                    if let target = event.target {
                        Image(systemName: "arrow.forward")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("交給")
                        HubAgentLabel(target, style: .compact)
                    }
                    Spacer(minLength: 0)
                    if let at = event.at {
                        Text(at, format: .dateTime.hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                HStack(spacing: 6) {
                    Text(event.kind.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                    if let status = event.status {
                        HubStatusLabel(status: status)
                    }
                }
                Text(event.text)
                    .font(.subheadline)
                    .lineLimit(4)
                Text(event.taskTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch event.kind {
        case .handoff: return .purple
        case .claimed: return .blue
        case .decision: return .indigo
        case .checkpoint: return .teal
        case .requeue: return .orange
        case .status: return event.status?.tint ?? .secondary
        default: return .secondary
        }
    }
}
