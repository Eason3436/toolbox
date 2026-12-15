import Foundation

/// 跨 AI 續作提示：上一位 AI、最新版本、摘要、未完成事項，加上一段可以直接貼給另一個 AI 的續作指令。
/// 指令只寫 MCP 工具名稱與工作區 ID、版本號，不含任何 token、金鑰或私人記憶。
/// 保存一律照工作區的保存模式（預設手動：要使用者明確同意才 save_checkpoint），用 expected_revision 防止覆蓋、
/// 每次保存用新的 request_key（只有同一次重試沿用）。
public struct WorkspaceContinuation: Sendable, Equatable {
    public var workspaceID: UUID
    public var title: String
    public var syncMode: SyncMode
    public var latestRevision: Int?
    public var lastAgent: String?
    public var lastSavedAt: Date?
    public var summary: String?
    public var nextSteps: [String]

    public init(detail: WorkspaceDetail) {
        workspaceID = detail.workspace.id
        title = detail.workspace.displayTitle
        syncMode = detail.workspace.syncMode
        let revision = detail.latestRevision ?? detail.version?.revision
        latestRevision = revision
        let latestSummary = detail.versions.first
        // 只在顯示的是最新版時拿它的內容；看歷史版本時不把舊內容當成目前進度。
        let latest = detail.version.flatMap { $0.revision == revision ? $0 : nil }
        lastAgent = latest?.actor ?? latestSummary?.actor
        lastSavedAt = latest?.createdAt ?? latestSummary?.createdAt
        let snapshotSummary = latest?.snapshot.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        summary = (snapshotSummary?.isEmpty == false ? snapshotSummary : nil)
            ?? latestSummary?.summary.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        nextSteps = (latest?.snapshot.nextSteps ?? [])
            .map { $0.displayText.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// 能不能產生續作指令：要有版本號（expected_revision 才有值）。
    public var isResumable: Bool { latestRevision != nil }

    /// 給另一個 AI 的續作指令（繁體中文）。`agentName` 是上一位 AI 的顯示名稱。
    public func prompt(lastAgentName: String?) -> String {
        var lines: [String] = []
        lines.append("請接續 AI Hub 工作區「\(title)」（workspace_id：\(workspaceID.uuidString.lowercased())）。")
        var step = 1
        func add(_ text: String) {
            lines.append("\(step). \(text)")
            step += 1
        }
        add("先用 find_workspace 確認是這個工作區，再用 resume_workspace 讀取最新版本，不要另建新的工作區。")
        if let latestRevision {
            let by = lastAgentName.map { "，上一位是 \($0)" } ?? ""
            add("App 上看到的最新版是第 \(latestRevision) 版\(by)；讀到的版本比這個新時以讀到的為準。")
        }
        add("保存前先看 get_continuity_policy。這個工作區的保存模式是「\(syncMode.label)」：\(policyLine)")
        add("保存時用 save_checkpoint，expected_revision 帶你讀到的最新版本號，request_key 每次保存都用新的（只有同一次重試才沿用），內容要包含完整的 draft、requirements、sources、summary、next_steps。")
        add("回應版本衝突時先重新讀取最新版、合併後再保存，不要覆蓋其他 AI 的版本；還原舊版要存成新版本。")
        add("私人工作區只在原本的權限內使用；不要把工作區內容貼到共用任務、公開 repo 或其他人的對話。")
        if let summary {
            lines.append("")
            lines.append("上一版摘要：\(summary)")
        }
        if !nextSteps.isEmpty {
            lines.append("")
            lines.append("未完成事項：")
            lines.append(contentsOf: nextSteps.map { "- \($0)" })
        }
        return lines.joined(separator: "\n")
    }

    private var policyLine: String {
        switch syncMode {
        case .manual, .unset:
            return "只有我明確同意時才保存 checkpoint。"
        case .milestone:
            return "只在我授權的階段完成時提出 checkpoint，仍要經過客戶端核准，不在背景保存所有對話。"
        case .other:
            return "App 不認得這個模式，請照 get_continuity_policy 的說明，沒有明確同意就不要保存。"
        }
    }
}

/// 任務⇄工作區雙向關聯：從已載入的共用任務找出連到這個工作區的（任務的 workspace_id 是唯一來源，不推測）。
public enum WorkspaceTaskLinks {
    public static func tasks(for workspaceID: UUID, in tasks: [CollaborationTask]) -> [CollaborationTask] {
        var seen = Set<String>()
        return TaskBoard.sorted(tasks.filter { task in
            guard let raw = task.workspaceID, let id = UUID(uuidString: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
            return id == workspaceID && seen.insert(task.id).inserted
        })
    }
}
