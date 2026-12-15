import SwiftUI
import UIKit
import HubKit

/// 跨 AI 續作提示：上一位 AI、最新版本、摘要、未完成事項，加一段可以複製給另一個 AI 的續作指令（不含 token）。
/// 只在看最新版時顯示；看歷史版本時不把舊內容當成目前進度。
struct WorkspaceContinuationCard: View {
    let continuation: WorkspaceContinuation
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("跨 AI 續作", systemImage: "arrow.triangle.2.circlepath")
            HStack(spacing: HubSpacing.xs) {
                if let agent = continuation.lastAgent {
                    Text("上一位")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HubAgentLabel(agent)
                } else {
                    Text("還沒有 AI 保存過")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let revision = continuation.latestRevision {
                    HubBadge(text: "第 \(revision.formatted()) 版", systemImage: "number")
                }
            }
            if let saved = continuation.lastSavedAt {
                HubTimestampText(saved, prefix: "保存於 ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let summary = continuation.summary {
                Text(MarkdownView.inline(summary))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !continuation.nextSteps.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("未完成事項")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(Array(continuation.nextSteps.prefix(5).enumerated()), id: \.offset) { _, step in
                        Label(step, systemImage: "circle.dashed")
                            .font(.subheadline)
                            .labelStyle(.titleAndIcon)
                    }
                    if continuation.nextSteps.count > 5 {
                        Text("還有 \((continuation.nextSteps.count - 5).formatted()) 項")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if continuation.isResumable {
                Button {
                    let name = continuation.lastAgent.map { AgentIdentity($0).displayName }
                    UIPasteboard.general.string = continuation.prompt(lastAgentName: name)
                    copied = true
                } label: {
                    Label(copied ? "已複製續作指令" : "複製續作指令", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .sensoryFeedback(.success, trigger: copied) { _, new in new }
                .accessibilityIdentifier("copyResumePrompt")
                Text("貼給下一個 AI（Claude、ChatGPT、Dot、Muse…）。指令只有工作區 ID、版本號和 MCP 工具步驟，不含任何登入資訊；保存照「\(continuation.syncMode.label)」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("伺服器沒有提供版本號，無法產生安全的續作指令（expected_revision 會是空的）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .hubCard()
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspaceContinuationCard")
    }
}

/// 相關任務：已載入的共用任務裡 workspace_id 指到這個工作區的（只看任務上明確寫的關聯，不用標題猜）。
struct WorkspaceRelatedTasksCard: View {
    let workspaceID: UUID
    @Environment(TaskCenterStore.self) private var store
    @State private var tasks: [CollaborationTask]?
    @State private var scanned = 0
    @State private var error: HubAPIError?

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("相關任務", systemImage: "checklist")
            if let tasks {
                if tasks.isEmpty {
                    Text("最近 \(scanned.formatted()) 筆共用任務裡，沒有連到這個工作區的。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(tasks) { task in
                        NavigationLink(value: TaskRoute(id: task.id, title: task.displayTitle)) {
                            CompactTaskLine(task: task)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("workspaceRelatedTask")
                    }
                    Text("從最近 \(scanned.formatted()) 筆共用任務找出的。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if let error {
                Label("讀不到任務：\(error.presentation.title)", systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .hubCard()
        .task(id: store.changeToken) { await load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspaceRelatedTasks")
    }

    private func load() async {
        do throws(HubAPIError) {
            let response = try await store.list(TaskListQuery(limit: 100))
            scanned = response.tasks.count
            tasks = WorkspaceTaskLinks.tasks(for: workspaceID, in: response.tasks)
            error = nil
        } catch {
            if case .cancelled = error { return }
            self.error = error
        }
    }
}

/// 工作區管理（建立、重新命名、封存、檢查點模式、還原）：伺服器還沒有這些 API，只說明，不放假按鈕。
struct WorkspaceManagementNote: View {
    var body: some View {
        Label {
            Text("建立、重新命名、封存與取消封存、切換保存模式、還原成新版本，要等 AI Hub 開放對應的 API；目前請在 AI 對話裡用 MCP 工具（create_workspace、set_workspace_sync、restore_workspace）操作。")
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
