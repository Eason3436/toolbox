import SwiftUI
import HubKit

/// Agent 收件匣的看板：依狀態分欄（待認領、進行中、等待確認、已完成，有失敗或其他狀態才多一欄）。
/// iPhone 一次一欄、左右滑換欄；iPad 並排。卡片點了打開任務詳情。篩選、搜尋跟列表同一套。
struct TaskBoardView: View {
    let model: TaskCenterModel
    let searchText: String
    let isCompact: Bool
    let reload: () async -> Void

    @Environment(TaskCenterStore.self) private var store

    var body: some View {
        let now = Date.now
        let visible = model.filtered(now: now)
        let columns = TaskBoard.columns(visible)
        ScrollView {
            VStack(alignment: .leading, spacing: HubSpacing.s) {
                SectionSummaryBar(model: model, now: now)
                if let error = model.error, !model.items.isEmpty {
                    HubStaleBanner(title: error.presentation.title, detail: "顯示的是上次讀到的任務。", systemImage: error.presentation.systemImage) {
                        await reload()
                    }
                    .padding(.horizontal, HubSpacing.m)
                }
                if model.filters.hasClientFilters {
                    Label("分類、Agent 與期限只篩選已載入的 \(model.items.count) 筆任務。", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, HubSpacing.m)
                }
                if !model.items.isEmpty {
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: HubSpacing.s) {
                            ForEach(columns) { column in
                                BoardColumnView(column: column, now: now)
                                    .containerRelativeFrame(.horizontal, count: isCompact ? 1 : 3, span: 1, spacing: HubSpacing.s)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .contentMargins(.horizontal, HubSpacing.m, for: .scrollContent)
                    .scrollIndicators(.hidden)
                    .accessibilityIdentifier("taskBoard")

                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.countText)
                        boardFooter
                        if isCompact, columns.count > 1 {
                            Text("左右滑動切換欄位。")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, HubSpacing.m)
                }
            }
            .padding(.vertical, HubSpacing.xs)
        }
        .background(Color.hubBackground)
    }

    @ViewBuilder
    private var boardFooter: some View {
        if model.isLoadingMore {
            HStack(spacing: HubSpacing.xs) {
                ProgressView()
                Text("正在讀取更多")
            }
        } else if let error = model.pageError {
            HStack {
                Text("下一頁讀取失敗：\(error.presentation.title)")
                Button("重試") { Task { await model.loadMore(store: store) } }
                    .buttonStyle(.borderless)
            }
        } else if model.nextOffset != nil {
            Button("讀取更多任務") { Task { await model.loadMore(store: store) } }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("boardLoadMore")
        } else if let fetchedAt = model.fetchedAt {
            HubTimestampText(fetchedAt, prefix: "已全部載入・", suffix: "更新")
        }
    }
}

/// 看板的一欄。
private struct BoardColumnView: View {
    let column: TaskBoard.Column
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.xs) {
            HStack(spacing: HubSpacing.xs) {
                Image(systemName: column.column.systemImage)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(column.column.title)
                    .font(.headline)
                Spacer(minLength: 0)
                Text(column.tasks.count.formatted())
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, HubSpacing.xs)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("boardColumn-\(column.column.rawValue)")

            if column.tasks.isEmpty {
                Text("沒有任務")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(Color.hubInset, in: RoundedRectangle(cornerRadius: HubRadius.inner, style: .continuous))
            } else {
                ForEach(column.tasks) { task in
                    NavigationLink(value: TaskRoute(id: task.id, title: task.displayTitle)) {
                        BoardCard(task: task, now: now)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(HubSpacing.s)
        .background(Color.hubCard, in: RoundedRectangle(cornerRadius: HubRadius.card, style: .continuous))
    }

    private var tint: Color {
        switch column.column {
        case .unclaimed: return .gray
        case .active: return .blue
        case .waiting: return .orange
        case .done: return .green
        case .stopped: return .red
        case .other: return .secondary
        }
    }
}

/// 看板上的任務卡：標題、狀態、期限、負責者、進度、交接。
private struct BoardCard: View {
    let task: CollaborationTask
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(task.displayTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            HubFlowLayout(spacing: 6) {
                HubStatusLabel(status: task.status)
                if let category = task.category {
                    HubBadge(text: category, systemImage: "folder")
                }
            }
            if let due = task.dueAt {
                TaskDueLabel(due: due, overdue: TaskCenterSection.isOverdue(task, now: now))
            }
            HStack(spacing: 4) {
                if let owner = task.owner {
                    HubAgentLabel(owner, style: .compact)
                } else {
                    Text("未指派")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let updated = task.updatedAt {
                    HubTimestampText(updated)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            if let progress = task.progress {
                TaskProgressLine(progress: progress)
            }
            if let handoff = task.handoff, let to = handoff.toAgent {
                Label("交接給 \(AgentIdentity(to).displayName)\(handoff.status.map { "・\($0)" } ?? "")", systemImage: "arrow.triangle.swap")
                    .font(.caption)
                    .foregroundStyle(.purple)
            }
        }
        .padding(HubSpacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hubInset, in: RoundedRectangle(cornerRadius: HubRadius.inner, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: HubRadius.inner, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint("打開任務詳情")
        .accessibilityIdentifier("boardCard")
    }
}
