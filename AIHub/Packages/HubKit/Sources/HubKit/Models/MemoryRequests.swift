import Foundation

/// `memories` 的查詢條件。
public struct MemoryListQuery: Sendable, Hashable {
    public var query: String
    public var limit: Int
    public var offset: Int
    public var archived: Bool
    public var scope: String?
    public var visibility: MemoryVisibility?
    /// 記憶庫篩選。只有伺服器支援記憶庫時才能帶（舊後端會忽略，變成沒有篩選）。
    public var libraryID: String?

    public static let pageSize = 30

    public init(query: String = "", limit: Int = MemoryListQuery.pageSize, offset: Int = 0, archived: Bool = false,
                scope: String? = nil, visibility: MemoryVisibility? = nil, libraryID: String? = nil) {
        self.libraryID = libraryID
        self.query = query
        self.limit = limit
        self.offset = offset
        self.archived = archived
        self.scope = scope
        self.visibility = visibility
    }

    public var arguments: [String: JSONValue] {
        var args: [String: JSONValue] = [
            "query": .string(query.trimmingCharacters(in: .whitespacesAndNewlines)),
            "limit": .number(Double(max(1, min(limit, 100)))),
            "offset": .number(Double(max(0, offset))),
            "archived": .bool(archived),
        ]
        if let scope, !scope.isEmpty { args["scope"] = .string(scope) }
        if let visibility { args["visibility"] = .string(visibility.rawValue) }
        if let libraryID { args["library_id"] = .string(libraryID) }
        return args
    }

    /// 同樣條件的下一頁。
    public func page(at offset: Int) -> MemoryListQuery {
        var copy = self
        copy.offset = offset
        return copy
    }
}

/// 標題、正文、搜尋標籤、分享範圍（新增與修改共用）。
public struct MemoryFields: Sendable, Hashable {
    public var title: String
    public var content: String
    public var searchTags: String
    public var visibility: MemoryVisibility

    public static let maxTitleLength = 1_000
    public static let maxContentLength = 500_000
    public static let maxTagsLength = 2_000

    public init(title: String, content: String, searchTags: String, visibility: MemoryVisibility) {
        self.title = title
        self.content = content
        self.searchTags = searchTags
        self.visibility = visibility
    }

    var normalizedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var normalizedTags: String { searchTags.trimmingCharacters(in: .whitespacesAndNewlines) }

    var arguments: [String: JSONValue] {
        [
            "title": .string(normalizedTitle),
            "content": .string(content),
            "search_tags": .string(normalizedTags),
            "visibility": .string(visibility.rawValue),
        ]
    }

    func validationIssue(allowed: [MemoryVisibility], requireContent: Bool) -> String? {
        if normalizedTitle.isEmpty { return "請輸入標題。" }
        if normalizedTitle.count > Self.maxTitleLength { return "標題太長（最多 \(Self.maxTitleLength) 字）。" }
        if requireContent, content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "請輸入正文。" }
        if content.count > Self.maxContentLength { return "正文太長（最多 \(Self.maxContentLength) 字）。" }
        if normalizedTags.count > Self.maxTagsLength { return "搜尋標籤太長。" }
        if !allowed.contains(visibility) {
            if visibility == .shared { return "App 不能把記憶改成共用。只有原本就是共用的記憶可以維持共用。" }
            return "不能使用這個分享範圍。"
        }
        return nil
    }
}

/// 新增記憶。`requestKey` 讓重送不會重複建立：同一份草稿重試時用同一個 key。
public struct MemoryCreate: Sendable, Hashable {
    public var requestKey: String
    public var fields: MemoryFields
    /// nil＝伺服器不支援記憶庫，或放在「未分類」。
    public var libraryID: String?

    public init(requestKey: String, fields: MemoryFields, libraryID: String? = nil) {
        self.libraryID = libraryID
        self.requestKey = requestKey
        self.fields = fields
    }

    public var arguments: [String: JSONValue] {
        var args = fields.arguments
        args["request_key"] = .string(requestKey)
        if let libraryID { args["library_id"] = .string(libraryID) }
        return args
    }

    public func validationIssue() -> String? {
        if UUID(uuidString: requestKey) == nil { return "請求代碼無效。" }
        return fields.validationIssue(allowed: MemoryVisibility.creatable, requireContent: true)
    }
}

/// 修改記憶：送完整的標題、正文、標籤與分享範圍，加上開始編輯時的版本號。
public struct MemoryUpdate: Sendable, Hashable {
    public var memoryID: String
    public var expectedRevision: Int
    public var fields: MemoryFields
    /// 修改前的分享範圍（決定能不能維持共用）。
    public var originalVisibility: MemoryVisibility?

    public init(memoryID: String, expectedRevision: Int, fields: MemoryFields, originalVisibility: MemoryVisibility?) {
        self.memoryID = memoryID
        self.expectedRevision = expectedRevision
        self.fields = fields
        self.originalVisibility = originalVisibility
    }

    public var arguments: [String: JSONValue] {
        var args = fields.arguments
        args["memory_id"] = .string(memoryID)
        args["expected_revision"] = .number(Double(expectedRevision))
        return args
    }

    public func validationIssue() -> String? {
        if memoryID.isEmpty { return "缺少記憶 ID。" }
        if expectedRevision < 0 { return "版本號無效。" }
        return fields.validationIssue(allowed: MemoryVisibility.allowedTargets(from: originalVisibility), requireContent: false)
    }
}

/// 封存或解除封存（不是刪除）。
public struct MemoryArchiveRequest: Sendable, Hashable {
    public var memoryID: String
    public var expectedRevision: Int
    public var archived: Bool

    public init(memoryID: String, expectedRevision: Int, archived: Bool) {
        self.memoryID = memoryID
        self.expectedRevision = expectedRevision
        self.archived = archived
    }

    public var arguments: [String: JSONValue] {
        [
            "memory_id": .string(memoryID),
            "expected_revision": .number(Double(expectedRevision)),
            "archived": .bool(archived),
        ]
    }

    public func validationIssue() -> String? {
        memoryID.isEmpty ? "缺少記憶 ID。" : nil
    }
}

/// 還原舊版：伺服器用那一版的內容建立新版本，保留目前的分享範圍。
public struct MemoryRestoreRequest: Sendable, Hashable {
    public var memoryID: String
    public var expectedRevision: Int
    public var revision: Int

    public init(memoryID: String, expectedRevision: Int, revision: Int) {
        self.memoryID = memoryID
        self.expectedRevision = expectedRevision
        self.revision = revision
    }

    public var arguments: [String: JSONValue] {
        [
            "memory_id": .string(memoryID),
            "expected_revision": .number(Double(expectedRevision)),
            "revision": .number(Double(revision)),
        ]
    }

    public func validationIssue() -> String? {
        if memoryID.isEmpty { return "缺少記憶 ID。" }
        if revision < 1 { return "版本號無效。" }
        if revision == expectedRevision { return "這已經是目前的版本。" }
        return nil
    }
}
