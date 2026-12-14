import Foundation

/// 記憶管理（V3）與記憶圖譜（V4）。同一個 `ai-hub-ios` 端點、POST、使用者 token。
public protocol MemoryAPI: Sendable {
    func memories(_ query: MemoryListQuery) async throws(HubAPIError) -> MemoryListResponse
    /// `revision` 是 nil 時讀目前版本。
    func memory(id: String, revision: Int?) async throws(HubAPIError) -> MemoryDetail
    func createMemory(_ request: MemoryCreate) async throws(HubAPIError) -> HubWriteResult
    func updateMemory(_ request: MemoryUpdate) async throws(HubAPIError) -> HubWriteResult
    func archiveMemory(_ request: MemoryArchiveRequest) async throws(HubAPIError) -> HubWriteResult
    func restoreMemory(_ request: MemoryRestoreRequest) async throws(HubAPIError) -> HubWriteResult
    func memoryGraph(_ query: MemoryGraphQuery) async throws(HubAPIError) -> MemoryGraph
    func linkMemories(_ request: MemoryLinkRequest) async throws(HubAPIError) -> HubWriteResult
    func unlinkMemories(_ request: MemoryLinkRequest) async throws(HubAPIError) -> HubWriteResult
}

/// 共用任務中心（V5）。
public protocol TaskCenterAPI: Sendable {
    func collaborationTasks(_ query: TaskListQuery) async throws(HubAPIError) -> CollaborationTaskList
    func taskDetail(id: String) async throws(HubAPIError) -> CollaborationTaskDetail
    func requeueTask(_ request: TaskRequeueRequest) async throws(HubAPIError) -> HubWriteResult
}

extension HubAPIClient: MemoryAPI {
    public func memories(_ query: MemoryListQuery) async throws(HubAPIError) -> MemoryListResponse {
        try await call(action: "memories", args: query.arguments, as: MemoryListResponse.self)
    }

    public func memory(id: String, revision: Int?) async throws(HubAPIError) -> MemoryDetail {
        guard !id.isEmpty else { throw .invalidInput("缺少記憶 ID。") }
        var args: [String: JSONValue] = ["memory_id": .string(id)]
        if let revision { args["revision"] = .number(Double(revision)) }
        return try await call(action: "memory", args: args, as: MemoryDetail.self)
    }

    public func createMemory(_ request: MemoryCreate) async throws(HubAPIError) -> HubWriteResult {
        if let issue = request.validationIssue() { throw .invalidInput(issue) }
        return try await call(action: "memory_create", args: request.arguments, as: HubWriteResult.self, isWrite: true)
    }

    public func updateMemory(_ request: MemoryUpdate) async throws(HubAPIError) -> HubWriteResult {
        if let issue = request.validationIssue() { throw .invalidInput(issue) }
        return try await call(action: "memory_update", args: request.arguments, as: HubWriteResult.self, isWrite: true)
    }

    public func archiveMemory(_ request: MemoryArchiveRequest) async throws(HubAPIError) -> HubWriteResult {
        if let issue = request.validationIssue() { throw .invalidInput(issue) }
        return try await call(action: "memory_archive", args: request.arguments, as: HubWriteResult.self, isWrite: true)
    }

    public func restoreMemory(_ request: MemoryRestoreRequest) async throws(HubAPIError) -> HubWriteResult {
        if let issue = request.validationIssue() { throw .invalidInput(issue) }
        return try await call(action: "memory_restore", args: request.arguments, as: HubWriteResult.self, isWrite: true)
    }

    public func memoryGraph(_ query: MemoryGraphQuery) async throws(HubAPIError) -> MemoryGraph {
        try await call(action: "memory_graph", args: query.arguments, as: MemoryGraph.self)
    }

    public func linkMemories(_ request: MemoryLinkRequest) async throws(HubAPIError) -> HubWriteResult {
        if let issue = request.validationIssue() { throw .invalidInput(issue) }
        return try await call(action: "memory_link", args: request.arguments, as: HubWriteResult.self, isWrite: true)
    }

    public func unlinkMemories(_ request: MemoryLinkRequest) async throws(HubAPIError) -> HubWriteResult {
        if let issue = request.validationIssue(isRemoval: true) { throw .invalidInput(issue) }
        return try await call(action: "memory_unlink", args: request.arguments, as: HubWriteResult.self, isWrite: true)
    }
}

extension HubAPIClient: TaskCenterAPI {
    public func collaborationTasks(_ query: TaskListQuery) async throws(HubAPIError) -> CollaborationTaskList {
        try await call(action: "collaboration_tasks", args: query.arguments, as: CollaborationTaskList.self)
    }

    public func taskDetail(id: String) async throws(HubAPIError) -> CollaborationTaskDetail {
        guard !id.isEmpty else { throw .invalidInput("缺少任務 ID。") }
        return try await call(action: "task_detail", args: ["task_id": .string(id)], as: CollaborationTaskDetail.self)
    }

    public func requeueTask(_ request: TaskRequeueRequest) async throws(HubAPIError) -> HubWriteResult {
        if let issue = request.validationIssue() { throw .invalidInput(issue) }
        return try await call(action: "task_requeue", args: request.arguments, as: HubWriteResult.self, isWrite: true)
    }
}
