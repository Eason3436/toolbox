import SwiftUI
import HubKit

/// 任務存檔點卡：最新的存檔點；伺服器有給歷史才列出各版本（點了看那一版和跟上一版的差異）。
/// 沒有歷史就明說只提供最新的。任務存檔點沒有還原 API，只能查看。
struct TaskCheckpointCard: View {
    let detail: CollaborationTaskDetail
    /// 點某一版。
    let select: (TaskCheckpoint) -> Void

    static let inlineLimit = 5

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("存檔點", systemImage: "square.and.arrow.down.on.square") {
                if let history = detail.checkpointHistory, !history.isEmpty {
                    Text("\(history.count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if let history = detail.checkpointHistory {
                if history.isEmpty {
                    note("伺服器回傳的存檔紀錄是空的。")
                } else {
                    ForEach(Array(history.prefix(Self.inlineLimit).enumerated()), id: \.offset) { index, checkpoint in
                        Button {
                            select(checkpoint)
                        } label: {
                            CheckpointHistoryRow(
                                checkpoint: checkpoint,
                                isLatest: index == 0,
                                diff: CheckpointDiff(from: CheckpointDiff.previous(of: checkpoint, in: history), to: checkpoint),
                                isLast: index == min(history.count, Self.inlineLimit) - 1
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("checkpointRow-\(checkpoint.revision.map(String.init) ?? "\(index)")")
                    }
                    if history.count > Self.inlineLimit {
                        Text("還有 \(history.count - Self.inlineLimit) 個較舊的存檔點")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let checkpoint = detail.checkpoint, !checkpoint.isEmpty {
                Button {
                    select(checkpoint)
                } label: {
                    CheckpointHistoryRow(checkpoint: checkpoint, isLatest: true, diff: nil, isLast: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("checkpointLatest")
                note("伺服器只提供最新的存檔點，沒有歷史版本，所以看不到前後差異。")
            } else {
                note("還沒有存檔點。")
            }
            Label("存檔點只能查看；伺服器沒有提供還原存檔點的功能。", systemImage: "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .hubCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("taskCheckpointCard")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 一個存檔點：版本、時間、誰存的、摘要，以及跟上一版比多了什麼（有歷史才有）。
private struct CheckpointHistoryRow: View {
    let checkpoint: TaskCheckpoint
    let isLatest: Bool
    let diff: CheckpointDiff?
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: HubSpacing.s) {
            VStack(spacing: 0) {
                Circle()
                    .fill(isLatest ? Color.accentColor : Color.hubSeparator)
                    .frame(width: 10, height: 10)
                    .padding(.top, 5)
                if !isLast {
                    Rectangle()
                        .fill(Color.hubSeparator)
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 12)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(checkpoint.revision.map { "第 \($0) 版" } ?? "沒有版本號")
                        .font(.subheadline.weight(.semibold))
                    if isLatest {
                        HubBadge(text: "最新", tint: .accentColor)
                    }
                    Spacer(minLength: 0)
                    if let saved = checkpoint.savedAt {
                        Text(HubTime.relative(saved))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let agent = checkpoint.agent {
                    HubAgentLabel(agent, style: .compact)
                }
                if let summary = checkpoint.summary {
                    Text(MarkdownView.inline(summary))
                        .font(.subheadline)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                if let diff, !diff.isFirst {
                    DiffSummaryLine(diff: diff)
                }
            }
            .padding(.bottom, isLast ? 0 : HubSpacing.s)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("看這個存檔點")
    }
}

/// 「+2 完成・+1 待辦・摘要更新」。
private struct DiffSummaryLine: View {
    let diff: CheckpointDiff

    var body: some View {
        if diff.isEmpty {
            Text("跟上一版沒有差異")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            HubFlowLayout(spacing: 4) {
                if !diff.newlyCompleted.isEmpty {
                    HubBadge(text: "完成 +\(diff.newlyCompleted.count)", tint: .green)
                }
                if !diff.addedNextSteps.isEmpty {
                    HubBadge(text: "待辦 +\(diff.addedNextSteps.count)", tint: .blue)
                }
                if !diff.droppedNextSteps.isEmpty {
                    HubBadge(text: "待辦 −\(diff.droppedNextSteps.count)", tint: .orange)
                }
                if !diff.addedDecisions.isEmpty {
                    HubBadge(text: "決定 +\(diff.addedDecisions.count)", tint: .indigo)
                }
                if diff.summaryChanged {
                    HubBadge(text: "摘要更新")
                }
            }
        }
    }
}

/// 一個存檔點的內容＋跟上一版的差異（伺服器有歷史才算得出來）。
struct TaskCheckpointDetailView: View {
    let checkpoint: TaskCheckpoint
    let history: [TaskCheckpoint]?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let history {
                let previous = CheckpointDiff.previous(of: checkpoint, in: history)
                let diff = CheckpointDiff(from: previous, to: checkpoint)
                Section {
                    if diff.isFirst {
                        Text("這是清單裡最早的存檔點，沒有上一版可以比較。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if diff.isEmpty {
                        Text("跟第 \(previous?.revision.map(String.init) ?? "前一") 版沒有差異。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        if diff.summaryChanged {
                            changeRow("摘要更新", systemImage: "text.alignleft", tint: .secondary, items: [], alwaysShown: true)
                        }
                        changeRow("新完成", systemImage: "checkmark.circle.fill", tint: .green, items: diff.newlyCompleted)
                        changeRow("新增待辦", systemImage: "plus.circle", tint: .blue, items: diff.addedNextSteps)
                        changeRow("拿掉的待辦（沒有出現在已完成）", systemImage: "minus.circle", tint: .orange, items: diff.droppedNextSteps)
                        changeRow("新決定", systemImage: "signpost.right", tint: .indigo, items: diff.addedDecisions)
                        changeRow("新資源", systemImage: "link", tint: .teal, items: diff.addedResources)
                    }
                } header: {
                    Text(previous?.revision.map { "跟第 \($0) 版比較" } ?? "跟上一版比較")
                }
                .accessibilityIdentifier("checkpointDiff")
            } else {
                Section {
                    Text("伺服器只提供最新的存檔點，沒有歷史版本，所以看不到前後差異。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Section("內容") {
                CheckpointContent(checkpoint: checkpoint)
            }
            Section {
                Label("存檔點只能查看；伺服器沒有提供還原存檔點的功能。", systemImage: "lock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(checkpoint.revision.map { "存檔點 第 \($0) 版" } ?? "存檔點")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
                    .accessibilityIdentifier("checkpointDoneButton")
            }
        }
        .accessibilityIdentifier("checkpointDetail")
    }

    @ViewBuilder
    private func changeRow(_ title: String, systemImage: String, tint: Color, items: [String], alwaysShown: Bool = false) -> some View {
        if items.isEmpty, !alwaysShown {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Label(items.isEmpty ? title : "\(title)・\(items.count)", systemImage: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                ForEach(Array(items.enumerated()), id: \.offset) { _, text in
                    Text(MarkdownView.inline(text))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
