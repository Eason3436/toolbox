import Foundation

/// `{"action":"overview","args":{}}` 的回應（規格書 §5.1，已部署的 V1 契約）。
public struct OverviewResponse: Decodable, Sendable, Equatable {
    /// 伺服器擷取資料的時間。
    public var capturedAt: Date?
    /// 最多 100 筆、依近期活動排序。總數看 `workspaceCount`，不要用陣列長度。
    public var workspaces: [WorkspaceSummary]
    /// 該使用者所有工作區數；伺服器沒給時是 nil（畫面顯示「—」，不拿陣列長度代替）。
    public var workspaceCount: Int?
    public var revisionCount: Int?
    /// Hub 全部的記憶數，不是這個使用者的私人記憶數。
    public var memoryCount: Int?
    /// status → 數量；Hub 共用任務的總計。
    public var taskCounts: [String: Int]?
    /// 最近最多 100 筆共用任務。
    public var tasks: [HubTask]
    public var agents: [HubAgent]
    public var preferences: ContinuityPreferences?
    public var testGrants: [TestGrant]
    /// Agent 的核准要求。nil＝伺服器的回應沒有這個欄位（目前 ai-hub-ios 沒提供）；[]＝有欄位但沒有要求。
    public var permissionRequests: [PermissionRequest]?
    /// 有幾筆子項目格式不符被略過（畫面要提示「部分資料無法顯示」）。
    public var skippedItemCount: Int

    /// 伺服器列表的上限（workspaces、tasks 各最多 100 筆）。
    public static let listLimit = 100

    enum CodingKeys: String, CodingKey {
        case capturedAt = "captured_at"
        case workspaces
        case workspaceCount = "workspace_count"
        case revisionCount = "revision_count"
        case memoryCount = "memory_count"
        case taskCounts = "task_counts"
        case tasks
        case agents
        case preferences
        case testGrants = "test_grants"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // 欄位都可以缺，但至少要有一個 overview 的欄位：否則像 {"error":…} 的 200 回應會被當成「全部是 0」顯示。
        let identifying: [CodingKeys] = [.capturedAt, .workspaces, .workspaceCount, .revisionCount, .memoryCount, .taskCounts, .tasks, .agents]
        guard identifying.contains(where: { container.contains($0) }) else {
            throw DecodingError.keyNotFound(CodingKeys.workspaces, .init(codingPath: [], debugDescription: "not an overview response"))
        }
        capturedAt = container.lossyDate(forKey: .capturedAt)
        let workspaces = try container.lossyArray(of: WorkspaceSummary.self, forKey: .workspaces)
        let tasks = try container.lossyArray(of: HubTask.self, forKey: .tasks)
        let agents = try container.lossyArray(of: HubAgent.self, forKey: .agents)
        let grants = try container.lossyArray(of: TestGrant.self, forKey: .testGrants)
        self.workspaces = workspaces.values
        self.tasks = tasks.values
        self.agents = agents.values
        self.testGrants = grants.values
        skippedItemCount = workspaces.skipped + tasks.skipped + agents.skipped + grants.skipped
        workspaceCount = container.lossyInt(forKey: .workspaceCount)
        revisionCount = container.lossyInt(forKey: .revisionCount)
        memoryCount = container.lossyInt(forKey: .memoryCount)
        if let raw = try? container.decodeIfPresent([String: JSONValue].self, forKey: .taskCounts) {
            taskCounts = raw.compactMapValues(\.intValue)
        } else {
            taskCounts = nil
        }
        preferences = try? container.decodeIfPresent(ContinuityPreferences.self, forKey: .preferences)
        if let root = (try? decoder.singleValueContainer().decode(JSONValue.self)).flatMap(JSONReader.init),
           let parsed = PermissionRequest.list(from: root) {
            permissionRequests = parsed.requests
            skippedItemCount += parsed.skipped
        } else {
            permissionRequests = nil
        }
    }

    public init(
        capturedAt: Date?,
        workspaces: [WorkspaceSummary],
        workspaceCount: Int?,
        revisionCount: Int?,
        memoryCount: Int?,
        taskCounts: [String: Int]?,
        tasks: [HubTask],
        agents: [HubAgent],
        preferences: ContinuityPreferences?,
        testGrants: [TestGrant],
        permissionRequests: [PermissionRequest]? = nil,
        skippedItemCount: Int = 0
    ) {
        self.capturedAt = capturedAt
        self.workspaces = workspaces
        self.workspaceCount = workspaceCount
        self.revisionCount = revisionCount
        self.memoryCount = memoryCount
        self.taskCounts = taskCounts
        self.tasks = tasks
        self.agents = agents
        self.preferences = preferences
        self.testGrants = testGrants
        self.permissionRequests = permissionRequests
        self.skippedItemCount = skippedItemCount
    }
}

extension OverviewResponse {
    /// 工作區列表是不是被上限截斷（只拿到最近 100 筆）。
    public var isWorkspaceListTruncated: Bool {
        if let total = workspaceCount { return total > workspaces.count }
        return workspaces.count >= Self.listLimit
    }

    /// 任務列表是不是被截斷：總數取 task_counts 的合計。
    public var isTaskListTruncated: Bool {
        if let total = totalTaskCount { return total > tasks.count }
        return tasks.count >= Self.listLimit
    }

    public var totalTaskCount: Int? {
        taskCounts.map { $0.values.reduce(0, +) }
    }

    /// 後端啟用的 Agent 數（`enabled` 是設定，不代表即時在線）。
    public var enabledAgentCount: Int {
        agents.filter(\.enabled).count
    }

    /// 依數量排序的任務狀態統計（數量相同時照狀態的固定順序）。
    public var sortedTaskCounts: [(status: TaskStatus, count: Int)] {
        guard let taskCounts else { return [] }
        return taskCounts
            .map { (status: TaskStatus(rawValue: $0.key), count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.status.sortOrder != rhs.status.sortOrder { return lhs.status.sortOrder < rhs.status.sortOrder }
                return lhs.status.rawValue < rhs.status.rawValue
            }
    }
}
