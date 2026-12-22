import Foundation

/// 新增自訂記憶庫。`requestKey` 讓重送不會重複建立。
public struct MemoryLibraryCreate: Sendable, Hashable {
    public var requestKey: String
    public var name: String

    public init(requestKey: String, name: String) {
        self.requestKey = requestKey
        self.name = name
    }

    public var arguments: [String: JSONValue] {
        ["request_key": .string(requestKey), "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines))]
    }

    public func validationIssue() -> String? {
        MemoryLibrary.nameIssue(name, existing: [])
    }
}

public struct MemoryLibraryRename: Sendable, Hashable {
    public var libraryID: String
    public var name: String
    public var expectedRevision: Int

    public init(libraryID: String, name: String, expectedRevision: Int) {
        self.libraryID = libraryID
        self.name = name
        self.expectedRevision = expectedRevision
    }

    public var arguments: [String: JSONValue] {
        [
            "library_id": .string(libraryID),
            "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines)),
            "expected_revision": .number(Double(expectedRevision)),
        ]
    }

    public func validationIssue() -> String? {
        libraryID.isEmpty ? "缺少記憶庫 ID。" : MemoryLibrary.nameIssue(name, existing: [])
    }
}

/// 移動記憶到另一個記憶庫：整批一起成功或一起失敗。不改記憶的內容、ID、版本與關聯。
public struct MemoryMoveRequest: Sendable, Hashable {
    public struct Item: Sendable, Hashable, Identifiable {
        public var memoryID: String
        /// 使用者看到的目前記憶庫；伺服器上已經不同就回 409。
        public var expectedLibraryID: String

        public init(memoryID: String, expectedLibraryID: String) {
            self.memoryID = memoryID
            self.expectedLibraryID = expectedLibraryID
        }

        public var id: String { memoryID }
    }

    public static let maxItems = 100

    public var items: [Item]
    public var libraryID: String
    /// 確認摘要是照這個版本的權限算的。
    public var expectedAccessRevision: Int

    public init(items: [Item], libraryID: String, expectedAccessRevision: Int) {
        self.items = items
        self.libraryID = libraryID
        self.expectedAccessRevision = expectedAccessRevision
    }

    public var arguments: [String: JSONValue] {
        [
            "library_id": .string(libraryID),
            "expected_acl_revision": .number(Double(expectedAccessRevision)),
            "items": .array(items.map {
                .object(["memory_id": .string($0.memoryID), "expected_library_id": .string($0.expectedLibraryID)])
            }),
        ]
    }

    public func validationIssue() -> String? {
        if libraryID.isEmpty { return "請選擇記憶庫。" }
        if items.isEmpty { return "請選擇要移動的記憶。" }
        if items.count > Self.maxItems { return "一次最多移動 \(Self.maxItems) 筆。" }
        return nil
    }
}

/// 送出權限變更；`expectedRevision` 是整份矩陣的版本。
public struct MemoryAccessUpdate: Sendable, Hashable {
    public var expectedRevision: Int
    public var changes: [MemoryAccessChange]

    public init(expectedRevision: Int, changes: [MemoryAccessChange]) {
        self.expectedRevision = expectedRevision
        self.changes = changes
    }

    public var arguments: [String: JSONValue] {
        [
            "expected_acl_revision": .number(Double(expectedRevision)),
            "changes": .array(changes.map {
                .object(["agent_id": .string($0.agentID), "library_id": .string($0.libraryID), "access": .string($0.to.rawValue)])
            }),
        ]
    }

    public func validationIssue() -> String? {
        if changes.isEmpty { return "沒有變更。" }
        if changes.count > 200 { return "一次最多送出 200 項變更。" }
        return nil
    }
}
