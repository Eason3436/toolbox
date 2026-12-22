import Foundation

/// 記憶庫分類與權限。只走 `ai-hub-ios`＋使用者登入；Agent token 不能呼叫這些 action。
public protocol MemoryLibraryAPI: Sendable {
    func memoryAccess() async throws(HubAPIError) -> MemoryAccessState
    func createLibrary(_ request: MemoryLibraryCreate) async throws(HubAPIError) -> HubWriteResult
    func renameLibrary(_ request: MemoryLibraryRename) async throws(HubAPIError) -> HubWriteResult
    func moveMemories(_ request: MemoryMoveRequest) async throws(HubAPIError) -> HubWriteResult
    func updateMemoryAccess(_ request: MemoryAccessUpdate) async throws(HubAPIError) -> HubWriteResult
    /// 開始在伺服器套用權限矩陣。
    func activateMemoryAccess(expectedRevision: Int) async throws(HubAPIError) -> HubWriteResult
}

extension HubAPIClient: MemoryLibraryAPI {
    public func memoryAccess() async throws(HubAPIError) -> MemoryAccessState {
        try await call(action: "memory_access", args: [:], as: MemoryAccessState.self)
    }

    public func createLibrary(_ request: MemoryLibraryCreate) async throws(HubAPIError) -> HubWriteResult {
        if let issue = request.validationIssue() { throw .invalidInput(issue) }
        return try await call(action: "memory_library_create", args: request.arguments, as: HubWriteResult.self, isWrite: true)
    }

    public func renameLibrary(_ request: MemoryLibraryRename) async throws(HubAPIError) -> HubWriteResult {
        if let issue = request.validationIssue() { throw .invalidInput(issue) }
        return try await call(action: "memory_library_rename", args: request.arguments, as: HubWriteResult.self, isWrite: true)
    }

    public func moveMemories(_ request: MemoryMoveRequest) async throws(HubAPIError) -> HubWriteResult {
        if let issue = request.validationIssue() { throw .invalidInput(issue) }
        return try await call(action: "memory_move", args: request.arguments, as: HubWriteResult.self, isWrite: true)
    }

    public func updateMemoryAccess(_ request: MemoryAccessUpdate) async throws(HubAPIError) -> HubWriteResult {
        if let issue = request.validationIssue() { throw .invalidInput(issue) }
        return try await call(action: "memory_access_update", args: request.arguments, as: HubWriteResult.self, isWrite: true)
    }

    public func activateMemoryAccess(expectedRevision: Int) async throws(HubAPIError) -> HubWriteResult {
        try await call(action: "memory_access_activate", args: ["expected_acl_revision": .number(Double(expectedRevision))],
                       as: HubWriteResult.self, isWrite: true)
    }
}
