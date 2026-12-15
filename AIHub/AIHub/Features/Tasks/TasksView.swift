import SwiftUI
import HubKit

/// 任務：依狀態篩選。統計數字來自 task_counts（全部任務），列表只有最近 100 筆。
/// MVP 只能看，不能認領、交接或完成。
struct TasksView: View {
    /// 顯示中才放導覽列的按鈕（任務頁四個分頁同時存在）。
    var isActive = true
    @Environment(HubStore.self) private var hub
    @State private var filter: TaskStatus?

    var body: some View {
        List {
            if case .loading = hub.overview.phase {
                HubSkeletonListSection(label: "正在讀取任務")
            }
            if case .loaded(let overview) = hub.overview.phase {
                Section {
                    OverviewStatusBanners()
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                .listSectionSpacing(.compact)

                Section {
                    StatusFilterBar(overview: overview, selection: $filter)
                        .listRowInsets(EdgeInsets(top: HubSpacing.xs, leading: 0, bottom: HubSpacing.xs, trailing: 0))
                        .listRowBackground(Color.clear)
                }

                let tasks = filtered(overview.tasks)
                Section {
                    ForEach(tasks) { task in
                        TaskRow(task: task)
                    }
                } header: {
                    if !tasks.isEmpty {
                        Text(filter.map { "\($0.label)・最近 \(tasks.count) 筆" } ?? "最近 \(tasks.count) 筆")
                    }
                } footer: {
                    footer(for: overview)
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            switch hub.overview.phase {
            case .loading:
                EmptyView()
            case .failed(let error):
                HubErrorState(error: error) { await hub.refreshOverview() }
            case .loaded(let overview):
                if overview.tasks.isEmpty {
                    HubEmptyState(title: "沒有任務", systemImage: "checklist", message: "AI 建立共用任務後會出現在這裡。")
                } else if filtered(overview.tasks).isEmpty, let filter {
                    HubEmptyState(
                        title: "最近 100 筆裡沒有「\(filter.label)」",
                        systemImage: filter.systemImage,
                        message: "統計數字包含全部任務；列表只有最近 100 筆。"
                    )
                }
            }
        }
        .refreshable { await hub.refreshOverview() }
        .toolbar {
            if isActive {
                ToolbarItem(placement: .topBarTrailing) {
                    HubRefreshButton()
                }
            }
        }
        .hubAnimation(value: filter)
    }

    private func filtered(_ tasks: [HubTask]) -> [HubTask] {
        guard let filter else { return tasks }
        return tasks.filter { $0.status == filter }
    }

    @ViewBuilder
    private func footer(for overview: OverviewResponse) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if overview.isTaskListTruncated {
                Text("列表只顯示最近 \(overview.tasks.count) 筆；篩選列上的數字是全部任務的統計。")
            }
            Text("這是 Hub 的共用任務。這個版本只能檢視，不能認領、交接或完成任務。")
        }
    }
}

/// 狀態篩選列：數量來自 task_counts。
private struct StatusFilterBar: View {
    let overview: OverviewResponse
    @Binding var selection: TaskStatus?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: HubSpacing.xs) {
                chip(title: "全部", count: overview.totalTaskCount, systemImage: "tray.full", isSelected: selection == nil) {
                    selection = nil
                }
                ForEach(statuses, id: \.self) { status in
                    chip(
                        title: status.label,
                        count: overview.taskCounts?[status.rawValue],
                        systemImage: status.systemImage,
                        isSelected: selection == status
                    ) {
                        selection = selection == status ? nil : status
                    }
                }
            }
            .padding(.horizontal, HubSpacing.m)
        }
        .scrollIndicators(.hidden)
    }

    /// task_counts 與列表裡出現過的狀態（排序固定）。
    private var statuses: [TaskStatus] {
        var set = Set(overview.taskCounts?.keys.map(TaskStatus.init(rawValue:)) ?? [])
        set.formUnion(overview.tasks.map(\.status))
        return set.sorted()
    }

    private func chip(title: String, count: Int?, systemImage: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
                Text(title)
                if let count {
                    Text(count.formatted())
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                }
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, HubSpacing.s)
            .padding(.vertical, 7)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background(isSelected ? Color.accentColor : Color.hubCard, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { "\(title)，\($0) 筆" } ?? title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct TaskRow: View {
    let task: HubTask
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(task.displayTitle)
                .font(.body.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: HubSpacing.xs))
            layout {
                HubStatusLabel(status: task.status)
                if let agent = task.assignedAgent {
                    HubAgentLabel(agent, style: .compact)
                } else {
                    Label("未指派", systemImage: "person.crop.circle.badge.questionmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer(minLength: 0)
                }
                if let updated = task.updatedAt {
                    HubTimestampText(updated)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let revision = task.revision {
                Text("任務版本 \(revision)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
