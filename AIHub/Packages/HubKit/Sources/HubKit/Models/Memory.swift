import Foundation

// 記憶管理（ai-hub-ios V3：memories、memory、memory_create、memory_update、memory_archive、memory_restore）。
// 回應欄位沒有正式規格，用容錯解碼：缺的欄位就是 nil，畫面照實顯示「沒有資料」，不補假內容。

/// 記憶的分享範圍。
public enum MemoryVisibility: Sendable, Hashable {
    case shared
    case personal
    case `private`
    case other(String)

    public init?(raw: String?) {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        switch raw.lowercased() {
        case "shared", "public", "team": self = .shared
        case "personal", "user", "own": self = .personal
        case "private", "secret": self = .private
        default: self = .other(raw)
        }
    }

    public var rawValue: String {
        switch self {
        case .shared: return "shared"
        case .personal: return "personal"
        case .private: return "private"
        case .other(let value): return value
        }
    }

    public var label: String {
        switch self {
        case .shared: return "共用"
        case .personal: return "個人"
        case .private: return "私人"
        case .other(let value): return value
        }
    }

    public var systemImage: String {
        switch self {
        case .shared: return "person.2.fill"
        case .personal: return "person.fill"
        case .private: return "lock.fill"
        case .other: return "questionmark.circle"
        }
    }

    public var explanation: String {
        switch self {
        case .shared: return "共用：其他有權限的 AI 和使用者都能讀到。"
        case .personal: return "個人：屬於你，你授權的 AI 可以讀到。"
        case .private: return "私人：只有你看得到，圖譜預設隱藏。"
        case .other(let value): return "伺服器標示為「\(value)」。"
        }
    }

    /// 新增記憶能選的範圍：個人或私人（App 不建立共用記憶）。
    public static let creatable: [MemoryVisibility] = [.personal, .private]

    /// 修改時能選的範圍。原本就是共用的可以維持共用；其他記憶不能被改成共用。
    /// 伺服器給了不認得的範圍時，可以維持原樣或改成個人／私人。
    public static func allowedTargets(from current: MemoryVisibility?) -> [MemoryVisibility] {
        switch current {
        case .shared?: return [.shared, .personal, .private]
        case .other(let raw)?: return [.other(raw), .personal, .private]
        case .personal?, .private?, nil: return creatable
        }
    }
}

/// 記憶原始來源（例如 Notion 頁面）。只接受 http／https 的連結。
public struct MemorySource: Sendable, Hashable {
    public var url: URL?
    public var title: String?
    public var kind: String?

    public init(url: URL?, title: String?, kind: String?) {
        self.url = url
        self.title = title
        self.kind = kind
    }

    public var isNotion: Bool {
        if kind?.lowercased().contains("notion") == true { return true }
        return url?.host?.lowercased().contains("notion") == true
    }

    public var label: String {
        if let title, !title.isEmpty { return title }
        if isNotion { return "Notion 頁面" }
        if let kind, !kind.isEmpty { return kind }
        return url?.host ?? "原始來源"
    }

    static func parse(_ reader: JSONReader) -> MemorySource? {
        var url: URL?
        var title = reader.string("source_title", "source_name", "notion_title")
        var kind = reader.string("source_type", "source_kind", "origin")

        for key in ["source_url", "notion_url", "source_page_url", "page_url", "url"] {
            if let raw = reader.string(key), let safe = SafeLink.url(from: raw) {
                url = safe
                break
            }
        }
        if let nested = reader.reader("source", "notion", "origin") {
            if url == nil {
                for key in ["url", "notion_url", "page_url", "href", "link", "source_url"] {
                    if let raw = nested.string(key), let safe = SafeLink.url(from: raw) {
                        url = safe
                        break
                    }
                }
            }
            title = title ?? nested.string("title", "name", "label", "page_title")
            kind = kind ?? nested.string("type", "kind", "provider", "source")
        } else if let raw = reader.string("source") {
            if let safe = SafeLink.url(from: raw) {
                url = url ?? safe
            } else {
                kind = kind ?? raw
            }
        }
        if reader.has("notion_page_id") || reader.has("notion_id") {
            kind = kind ?? "notion"
        }
        guard url != nil || title != nil || kind != nil else { return nil }
        return MemorySource(url: url, title: title, kind: kind)
    }
}

/// 一筆記憶（列表與詳情共用；列表通常沒有完整正文）。
public struct MemoryRecord: Decodable, Sendable, Hashable, Identifiable {
    public var id: String
    public var memoryKey: String?
    public var title: String
    /// 完整正文（Markdown）。列表回應通常沒有。
    public var content: String?
    /// 列表的摘要／片段。
    public var excerpt: String?
    /// 搜尋標籤（伺服器的原始字串）。
    public var searchTags: String?
    public var visibility: MemoryVisibility?
    /// 來源分類。
    public var scope: String?
    public var revision: Int?
    public var updatedAt: Date?
    /// 伺服器有給才有；畫面不自己推算建立時間。
    public var createdAt: Date?
    public var archived: Bool
    public var archivedAt: Date?
    public var source: MemorySource?
    /// 伺服器明確說不能編輯時是 false；沒說是 nil。
    public var editable: Bool?
    /// 所屬記憶庫；伺服器不支援記憶庫時是 nil。
    public var libraryID: String?

    public init(
        id: String, memoryKey: String? = nil, title: String, content: String? = nil, excerpt: String? = nil,
        searchTags: String? = nil, visibility: MemoryVisibility?, scope: String? = nil, revision: Int?,
        updatedAt: Date?, createdAt: Date? = nil, archived: Bool = false, archivedAt: Date? = nil,
        source: MemorySource? = nil, editable: Bool? = nil, libraryID: String? = nil
    ) {
        self.libraryID = libraryID
        self.id = id
        self.memoryKey = memoryKey
        self.title = title
        self.content = content
        self.excerpt = excerpt
        self.searchTags = searchTags
        self.visibility = visibility
        self.scope = scope
        self.revision = revision
        self.updatedAt = updatedAt
        self.createdAt = createdAt
        self.archived = archived
        self.archivedAt = archivedAt
        self.source = source
        self.editable = editable
    }

    public init(from decoder: any Decoder) throws {
        let reader = try JSONReader.root(from: decoder, expecting: "memory")
        guard let record = MemoryRecord(reader: reader) else {
            throw DecodingError.keyNotFound(DynamicKey("id"), .init(codingPath: decoder.codingPath, debugDescription: "memory id missing"))
        }
        self = record
    }

    init?(reader: JSONReader) {
        guard let id = reader.string("id", "memory_id") else { return nil }
        self.id = id
        memoryKey = reader.string("memory_key", "key")
        title = reader.string("title", "name") ?? ""
        content = reader.object["content"]?.stringValue ?? reader.object["body"]?.stringValue ?? reader.object["markdown"]?.stringValue
        excerpt = reader.string("excerpt", "snippet", "preview", "summary", "headline")
        searchTags = Self.tags(reader.value("search_tags", "tags", "keywords"))
        visibility = MemoryVisibility(raw: reader.string("visibility", "share_scope", "sharing"))
        scope = reader.string("scope", "category", "source_scope", "group")
        revision = reader.int("revision", "current_revision", "version")
        updatedAt = reader.date("updated_at", "updatedAt", "last_edited_at", "modified_at")
        createdAt = reader.date("created_at", "createdAt")
        archivedAt = reader.date("archived_at")
        let status = reader.string("status", "state")?.lowercased()
        archived = reader.bool("archived", "is_archived") ?? (archivedAt != nil || status == "archived")
        source = MemorySource.parse(reader)
        editable = reader.bool("editable", "can_edit", "is_editable")
        libraryID = reader.string("library_id")
    }

    /// 搜尋標籤：字串照原樣；陣列用「, 」接起來（之後送回去也是字串）。
    static func tags(_ value: JSONValue?) -> String? {
        switch value {
        case .string(let string)?:
            return string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : string
        case .array(let items)?:
            let parts = items.compactMap { JSONReader.text($0)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        default:
            return nil
        }
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let key = memoryKey, !key.isEmpty { return key }
        return "未命名記憶"
    }

    /// 列表顯示的一兩行：伺服器的摘要，沒有就用正文開頭（去掉 Markdown 記號）。
    public var previewText: String? {
        if let excerpt, !excerpt.isEmpty { return MarkdownText.plain(excerpt, limit: 160) }
        if let content, !content.isEmpty { return MarkdownText.plain(content, limit: 160) }
        return nil
    }

    public var tagList: [String] {
        MemoryTags.split(searchTags)
    }

    /// 能不能在 App 裡修改。
    public var editability: MemoryEditability {
        if editable == false { return .notEditable }
        if archived { return .archived }
        if revision == nil { return .missingRevision }
        return .editable
    }
}

public enum MemoryEditability: Sendable, Equatable {
    case editable
    case archived
    case notEditable
    /// 沒有版本號就無法安全修改（伺服器用版本號擋衝突）。
    case missingRevision

    public var reason: String? {
        switch self {
        case .editable: return nil
        case .archived: return "這筆記憶已封存。要修改請先解除封存。"
        case .notEditable: return "伺服器標示這筆記憶不能由你修改。"
        case .missingRevision: return "伺服器沒有提供這筆記憶的版本號，App 無法確認不會覆蓋別人的修改，所以不開放編輯。"
        }
    }
}

public enum MemoryTags {
    /// 顯示用：依逗號、頓號、換行或 # 分開；都沒有時依空白分開。
    public static func split(_ raw: String?) -> [String] {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let strong: Set<Character> = [",", "，", "、", ";", "；", "\n", "#"]
        let hasStrong = raw.contains { strong.contains($0) }
        let parts = raw.split { hasStrong ? strong.contains($0) : $0.isWhitespace }
        var seen = Set<String>()
        var result: [String] = []
        for part in parts {
            let tag = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty, seen.insert(tag.lowercased()).inserted else { continue }
            result.append(tag)
        }
        return result
    }
}

/// 來源分類（列表的 sources、圖譜的 groups）。
public struct MemoryScopeGroup: Sendable, Hashable, Identifiable {
    public var scope: String
    public var title: String?
    public var count: Int?

    public init(scope: String, title: String? = nil, count: Int? = nil) {
        self.scope = scope
        self.title = title
        self.count = count
    }

    public var id: String { scope }

    public var displayTitle: String {
        if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty { return title }
        return scope
    }

    /// 接受字串陣列、物件陣列，或 `{scope: count}`／`{scope: {title, count}}` 的字典。
    static func list(from value: JSONValue?) -> [MemoryScopeGroup] {
        var groups: [MemoryScopeGroup] = []
        switch value {
        case .array(let items)?:
            for item in items {
                if let text = JSONReader.text(item) {
                    groups.append(MemoryScopeGroup(scope: text))
                } else if let reader = JSONReader(item),
                          let scope = reader.string("scope", "id", "key", "source", "name", "category") {
                    groups.append(MemoryScopeGroup(
                        scope: scope,
                        title: reader.string("title", "label", "name", "display_name"),
                        count: reader.int("count", "total", "memory_count", "memories")
                    ))
                }
            }
        case .object(let map)?:
            for (scope, entry) in map {
                if let count = entry.intValue {
                    groups.append(MemoryScopeGroup(scope: scope, count: count))
                } else if let reader = JSONReader(entry) {
                    groups.append(MemoryScopeGroup(scope: scope, title: reader.string("title", "label", "name"), count: reader.int("count", "total")))
                } else {
                    groups.append(MemoryScopeGroup(scope: scope))
                }
            }
        default:
            break
        }
        var seen = Set<String>()
        return groups
            .filter { seen.insert($0.scope).inserted }
            .sorted { lhs, rhs in
                if (lhs.count ?? -1) != (rhs.count ?? -1) { return (lhs.count ?? -1) > (rhs.count ?? -1) }
                return lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) == .orderedAscending
            }
    }
}

/// `memories` 的回應。
public struct MemoryListResponse: Decodable, Sendable, Equatable {
    public var memories: [MemoryRecord]
    public var total: Int?
    /// nil 代表沒有下一頁。
    public var nextOffset: Int?
    public var sources: [MemoryScopeGroup]
    /// 解不開而略過的筆數。
    public var skippedItemCount: Int

    public init(memories: [MemoryRecord], total: Int?, nextOffset: Int?, sources: [MemoryScopeGroup], skippedItemCount: Int = 0) {
        self.memories = memories
        self.total = total
        self.nextOffset = nextOffset
        self.sources = sources
        self.skippedItemCount = skippedItemCount
    }

    public init(from decoder: any Decoder) throws {
        let root = try JSONReader.root(from: decoder, expecting: "memories response")
        guard let items = root.array("memories", "items", "results") else {
            throw DecodingError.keyNotFound(DynamicKey("memories"), .init(codingPath: decoder.codingPath, debugDescription: "memories missing"))
        }
        var memories: [MemoryRecord] = []
        var skipped = 0
        var seen = Set<String>()
        for item in items {
            if let reader = JSONReader(item), let record = MemoryRecord(reader: reader) {
                if seen.insert(record.id).inserted { memories.append(record) }
            } else {
                skipped += 1
            }
        }
        self.memories = memories
        skippedItemCount = skipped
        total = root.int("total", "count", "total_count")
        nextOffset = root.int("next_offset", "nextOffset")
        sources = MemoryScopeGroup.list(from: root.value("sources", "scopes", "groups"))
    }
}

/// 歷史版本列表的一筆。
public struct MemoryVersionSummary: Sendable, Hashable, Identifiable {
    public var revision: Int
    public var createdAt: Date?
    public var actor: String?
    public var title: String?
    public var summary: String?
    public var action: String?
    public var visibility: MemoryVisibility?
    /// 還原產生的版本：從第幾版還原。
    public var restoredFrom: Int?

    public init(revision: Int, createdAt: Date?, actor: String? = nil, title: String? = nil, summary: String? = nil,
                action: String? = nil, visibility: MemoryVisibility? = nil, restoredFrom: Int? = nil) {
        self.revision = revision
        self.createdAt = createdAt
        self.actor = actor
        self.title = title
        self.summary = summary
        self.action = action
        self.visibility = visibility
        self.restoredFrom = restoredFrom
    }

    public var id: Int { revision }

    init?(reader: JSONReader) {
        guard let revision = reader.int("revision", "version", "rev") else { return nil }
        self.revision = revision
        createdAt = reader.date("created_at", "saved_at", "updated_at", "at")
        actor = reader.string("actor", "editor", "created_by", "updated_by", "agent", "author")
        title = reader.string("title")
        summary = reader.string("summary", "change_summary", "change", "note", "reason", "message")
        action = reader.string("action", "operation", "kind", "type", "event")
        visibility = MemoryVisibility(raw: reader.string("visibility"))
        restoredFrom = reader.int("restored_from", "restored_from_revision", "source_revision")
    }
}

/// 某一版的完整內容。
public struct MemoryVersion: Sendable, Hashable {
    public var revision: Int?
    public var title: String?
    public var content: String?
    public var searchTags: String?
    public var visibility: MemoryVisibility?
    public var createdAt: Date?
    public var actor: String?
    public var summary: String?

    public init(revision: Int?, title: String?, content: String?, searchTags: String? = nil, visibility: MemoryVisibility? = nil,
                createdAt: Date? = nil, actor: String? = nil, summary: String? = nil) {
        self.revision = revision
        self.title = title
        self.content = content
        self.searchTags = searchTags
        self.visibility = visibility
        self.createdAt = createdAt
        self.actor = actor
        self.summary = summary
    }

    init(reader: JSONReader) {
        revision = reader.int("revision", "version", "rev")
        title = reader.string("title")
        content = reader.object["content"]?.stringValue ?? reader.object["body"]?.stringValue ?? reader.object["markdown"]?.stringValue
        searchTags = MemoryRecord.tags(reader.value("search_tags", "tags"))
        visibility = MemoryVisibility(raw: reader.string("visibility"))
        createdAt = reader.date("created_at", "saved_at", "updated_at", "at")
        actor = reader.string("actor", "editor", "created_by", "updated_by", "agent", "author")
        summary = reader.string("summary", "change_summary", "change", "note", "reason")
    }
}

/// `memory` 的回應：目前的記憶、顯示的版本、全部版本列表。
public struct MemoryDetail: Decodable, Sendable, Equatable {
    public var memory: MemoryRecord
    /// 這次回傳的版本內容（指定 revision 時是那一版）。
    public var version: MemoryVersion?
    /// 新的在前，每個版本號只出現一次。
    public var versions: [MemoryVersionSummary]

    public init(memory: MemoryRecord, version: MemoryVersion?, versions: [MemoryVersionSummary]) {
        self.memory = memory
        self.version = version
        self.versions = Self.normalized(versions)
    }

    public init(from decoder: any Decoder) throws {
        let root = try JSONReader.root(from: decoder, expecting: "memory detail")
        let memoryReader = root.reader("memory", "item") ?? root
        guard let memory = MemoryRecord(reader: memoryReader) else {
            throw DecodingError.keyNotFound(DynamicKey("memory"), .init(codingPath: decoder.codingPath, debugDescription: "memory missing"))
        }
        self.memory = memory
        version = root.reader("version", "revision_detail").map(MemoryVersion.init(reader:))
        let raw = root.array("versions", "history", "revisions") ?? []
        versions = Self.normalized(raw.compactMap { JSONReader($0).flatMap(MemoryVersionSummary.init(reader:)) })
    }

    static func normalized(_ versions: [MemoryVersionSummary]) -> [MemoryVersionSummary] {
        var seen = Set<Int>()
        return versions
            .sorted { $0.revision > $1.revision }
            .filter { seen.insert($0.revision).inserted }
    }

    /// 目前（最新）的版本號：記憶本身的 revision，沒有時用歷史列表裡最大的。
    public var currentRevision: Int? {
        memory.revision ?? versions.first?.revision
    }

    /// 畫面顯示的是哪一版。
    public var shownRevision: Int? {
        version?.revision ?? currentRevision
    }

    /// 顯示的是舊版本（不是目前版本）。
    public var isShowingHistory: Bool {
        guard let shown = version?.revision, let current = currentRevision else { return false }
        return shown != current
    }

    public var shownTitle: String {
        if isShowingHistory, let title = version?.title, !title.isEmpty { return title }
        return memory.displayTitle
    }

    public var shownContent: String? {
        if isShowingHistory { return version?.content }
        return memory.content ?? version?.content
    }

    public var shownTags: String? {
        if isShowingHistory { return version?.searchTags }
        return memory.searchTags ?? version?.searchTags
    }

    public var shownVisibility: MemoryVisibility? {
        if isShowingHistory { return version?.visibility ?? memory.visibility }
        return memory.visibility
    }

    public func summary(for revision: Int) -> MemoryVersionSummary? {
        versions.first { $0.revision == revision }
    }
}

/// 只當錯誤訊息用的 CodingKey。
struct DynamicKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}
