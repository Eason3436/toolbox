import SwiftUI
import HubKit

/// 交接接力：A → B → C（舊的在前）。只有兩個以上的 Agent 才顯示。
struct HandoffRelayView: View {
    let chain: [String]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(chain.enumerated()), id: \.offset) { index, agent in
                    if index > 0 {
                        Image(systemName: "arrow.forward")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    HubAgentLabel(agent, style: .compact)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Color.hubInset, in: Capsule())
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("交接接力：\(chain.map { AgentIdentity($0).displayName }.joined(separator: "、然後交給"))")
        .accessibilityIdentifier("handoffRelay")
    }
}

/// 交接列：誰交給誰、時間、備註、附了多少資料。點了打開詳情。
struct HandoffRow: View {
    let handoff: TaskHandoff

    var body: some View {
        HStack(alignment: .top, spacing: HubSpacing.s) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: HubSpacing.xs) {
                    agent(handoff.from)
                    Image(systemName: "arrow.forward")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("交給")
                    agent(handoff.to)
                    Spacer(minLength: 0)
                    if let at = handoff.at {
                        Text(HubTime.relative(at))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let note = handoff.note {
                    Text(MarkdownView.inline(note))
                        .font(.subheadline)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
                HubFlowLayout(spacing: 6) {
                    HandoffStatusBadge(handoff: handoff)
                    if handoff.hasCarriedData {
                        if !handoff.carriedItems.isEmpty {
                            HubBadge(text: "附 \(handoff.carriedItems.count) 項資料", systemImage: "shippingbox", tint: .blue)
                        }
                        if !handoff.lostItems.isEmpty {
                            HubBadge(text: "遺失 \(handoff.lostItems.count) 項", systemImage: "exclamationmark.triangle", tint: .orange)
                        }
                        if handoff.checkpoint != nil {
                            HubBadge(text: "當時存檔點", systemImage: "square.and.arrow.down", tint: .teal)
                        }
                    } else {
                        HubBadge(text: "沒有附傳遞資料", systemImage: "shippingbox")
                    }
                }
            }
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("打開交接詳情")
    }

    @ViewBuilder
    private func agent(_ raw: String?) -> some View {
        if let raw {
            HubAgentLabel(raw, style: .compact)
        } else {
            Text("（未記錄）").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// 交接狀態：伺服器的原字串；沒寫狀態就是「沒有狀態」，不當成接受。
struct HandoffStatusBadge: View {
    let handoff: TaskHandoff

    var body: some View {
        if let status = handoff.status {
            HubBadge(text: Self.label(status), systemImage: handoff.isSettled ? "checkmark.circle" : "hourglass", tint: handoff.isSettled ? .green : .purple)
        } else {
            HubBadge(text: "沒有狀態", systemImage: "questionmark.circle")
        }
    }

    static func label(_ raw: String) -> String {
        switch raw.lowercased() {
        case "pending", "requested", "open", "waiting": return "等待接手"
        case "accepted": return "已接手"
        case "completed", "done": return "已完成"
        case "rejected", "declined": return "已拒絕"
        case "cancelled", "canceled": return "已取消"
        case "expired": return "已過期"
        default: return raw
        }
    }
}

/// 交接詳情：誰交給誰、備註、傳遞的資料（依種類）、遺失的項目、交接當時的存檔點。
/// 交接紀錄沒附資料時明說；目前的存檔點另外標「不是交接當時的」，不冒充。
struct HandoffDetailView: View {
    let handoff: TaskHandoff
    /// 任務目前的存檔點（只在交接沒附資料時當參考，並清楚標示）。
    let currentCheckpoint: TaskCheckpoint?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: HubSpacing.s) {
                    HStack(spacing: HubSpacing.s) {
                        agentColumn("交出", handoff.from)
                        Image(systemName: "arrow.forward")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("交給")
                        agentColumn("接手", handoff.to)
                    }
                    HubFlowLayout(spacing: 6) {
                        HandoffStatusBadge(handoff: handoff)
                        if let at = handoff.at {
                            HubBadge(text: HubTime.dateTime(at), systemImage: "clock")
                        } else {
                            HubBadge(text: "沒有時間紀錄", systemImage: "clock")
                        }
                    }
                }
                .padding(.vertical, 4)
                if let note = handoff.note {
                    MarkdownView(note)
                }
            }

            if handoff.hasCarriedData {
                ForEach(groups, id: \.kind) { group in
                    Section {
                        ForEach(Array(group.items.enumerated()), id: \.offset) { _, item in
                            itemRow(item)
                        }
                    } header: {
                        Label("\(group.kind.label)・\(group.items.count)", systemImage: group.kind.systemImage)
                    }
                }
                if !handoff.lostItems.isEmpty {
                    Section {
                        ForEach(Array(handoff.lostItems.enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 2) {
                                Label(item.text, systemImage: item.kind.systemImage)
                                    .font(.subheadline)
                                Text(item.lostReason.map { "原因：\($0)" } ?? "伺服器沒有記錄原因")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } header: {
                        Label("沒有傳過去・\(handoff.lostItems.count)", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    } footer: {
                        Text("交接紀錄標示這些項目沒有交給接手的 Agent。")
                    }
                    .accessibilityIdentifier("handoffLostItems")
                }
                if let checkpoint = handoff.checkpoint {
                    Section {
                        CheckpointContent(checkpoint: checkpoint)
                    } header: {
                        Label("交接當時的存檔點", systemImage: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("handoffCheckpoint")
                }
            } else {
                Section {
                    Label("這筆交接紀錄沒有附傳遞資料。伺服器只記錄了誰交給誰\(handoff.note == nil ? "" : "和備註")。", systemImage: "shippingbox")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("handoffNoPayload")
                }
                if let currentCheckpoint, !currentCheckpoint.isEmpty {
                    Section {
                        CheckpointContent(checkpoint: currentCheckpoint)
                    } header: {
                        Label("目前的存檔點（不是交接當時的）", systemImage: "square.and.arrow.down")
                    } footer: {
                        Text("這是任務現在的存檔點，可能在交接之後才更新，只供參考。")
                    }
                    .accessibilityIdentifier("handoffCurrentCheckpoint")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("交接詳情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
                    .accessibilityIdentifier("handoffDoneButton")
            }
        }
        .accessibilityIdentifier("handoffDetail")
    }

    private struct KindGroup {
        var kind: HandoffItem.Kind
        var items: [HandoffItem]
    }

    private var groups: [KindGroup] {
        let carried = handoff.carriedItems
        return HandoffItem.Kind.allCases.compactMap { kind in
            let items = carried.filter { $0.kind == kind }
            return items.isEmpty ? nil : KindGroup(kind: kind, items: items)
        }
    }

    @ViewBuilder
    private func itemRow(_ item: HandoffItem) -> some View {
        if let url = item.url {
            Button {
                openURL(url)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.text)
                            .font(.subheadline)
                            .multilineTextAlignment(.leading)
                        Text(url.host ?? url.absoluteString)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.forward.square")
                        .accessibilityHidden(true)
                }
            }
        } else {
            Text(MarkdownView.inline(item.text))
                .font(.subheadline)
                .textSelection(.enabled)
        }
    }

    private func agentColumn(_ title: String, _ raw: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let raw {
                HubAgentLabel(raw)
            } else {
                Text("未記錄")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// 存檔點內容（列在 List 的 Section 裡）：版本、時間、誰存的、摘要、完成／待辦／決定。
struct CheckpointContent: View {
    let checkpoint: TaskCheckpoint

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.xs) {
            HubFlowLayout(spacing: 6) {
                if let revision = checkpoint.revision {
                    HubBadge(text: "第 \(revision) 版", systemImage: "number")
                }
                if let saved = checkpoint.savedAt {
                    HubBadge(text: HubTime.dateTime(saved), systemImage: "clock")
                }
                if let agent = checkpoint.agent {
                    HubAgentLabel(agent, style: .compact)
                }
            }
            if let summary = checkpoint.summary {
                Text(MarkdownView.inline(summary))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
        checklist("已完成", systemImage: "checkmark.circle.fill", tint: .green, items: checkpoint.completedSteps.map(\.text))
        checklist("待完成", systemImage: "circle", tint: .secondary, items: checkpoint.nextSteps.map(\.text))
        checklist("決定", systemImage: "signpost.right", tint: .indigo, items: checkpoint.decisions.map(\.text))
    }

    @ViewBuilder
    private func checklist(_ title: String, systemImage: String, tint: Color, items: [String]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(title)・\(items.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(Array(items.enumerated()), id: \.offset) { _, text in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: systemImage)
                            .font(.caption)
                            .foregroundStyle(tint)
                            .accessibilityHidden(true)
                        Text(MarkdownView.inline(text))
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title)：\(items.joined(separator: "、"))")
        }
    }
}
