import Foundation

// 記憶圖譜（ai-hub-ios V4：memory_graph、memory_link、memory_unlink）。
// 分類中心與成員的連線是前端依 scope 畫的，只代表「同一個分類」，不是記憶之間的關聯；
// 只有伺服器 links 裡的才是關聯。

/// 記憶之間的關聯。related 是雙向；其餘有方向（source → target）。
public enum MemoryRelation: Sendable, Hashable {
    case related
    case references
    case continues
    case supersedes
    case other(String)

    public init(raw: String?) {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case nil, "", "related", "relates_to", "related_to": self = .related
        case "references", "reference", "refers_to": self = .references
        case "continues", "continuation", "continues_from": self = .continues
        case "supersedes", "replaces": self = .supersedes
        case let value?: self = .other(value)
        }
    }

    public var rawValue: String {
        switch self {
        case .related: return "related"
        case .references: return "references"
        case .continues: return "continues"
        case .supersedes: return "supersedes"
        case .other(let value): return value
        }
    }

    /// App 能建立的四種。
    public static let supported: [MemoryRelation] = [.related, .references, .continues, .supersedes]

    /// 預設的方向性；伺服器的 link 有標示時以伺服器為準。不認得的關聯不畫方向。
    public var isDirectedByDefault: Bool {
        switch self {
        case .related, .other: return false
        case .references, .continues, .supersedes: return true
        }
    }

    public var label: String {
        switch self {
        case .related: return "相關"
        case .references: return "參考"
        case .continues: return "延續"
        case .supersedes: return "取代"
        case .other(let value): return value
        }
    }

    /// 從 source 看出去的說法（「A 參考 B」）。
    public var forwardPhrase: String {
        switch self {
        case .related: return "相關於"
        case .references: return "參考了"
        case .continues: return "延續自"
        case .supersedes: return "取代了"
        case .other(let value): return value
        }
    }

    /// 從 target 看回去的說法（「B 被 A 參考」）。
    public var backwardPhrase: String {
        switch self {
        case .related: return "相關於"
        case .references: return "被參考於"
        case .continues: return "延續到"
        case .supersedes: return "被取代於"
        case .other(let value): return "（反向）\(value)"
        }
    }

    public var explanation: String {
        switch self {
        case .related: return "兩筆記憶互相有關（雙向）。"
        case .references: return "這筆記憶參考了另一筆（有方向）。"
        case .continues: return "這筆記憶延續另一筆的內容（有方向）。"
        case .supersedes: return "這筆記憶取代了另一筆（有方向）。"
        case .other: return "伺服器定義的關聯。"
        }
    }

    public var systemImage: String {
        switch self {
        case .related: return "link"
        case .references: return "arrow.up.right"
        case .continues: return "arrow.turn.down.right"
        case .supersedes: return "arrow.triangle.2.circlepath"
        case .other: return "questionmark.circle"
        }
    }
}

public struct MemoryGraphNode: Sendable, Hashable, Identifiable {
    public var id: String
    public var memoryKey: String?
    public var title: String
    public var visibility: MemoryVisibility?
    public var revision: Int?
    public var updatedAt: Date?
    public var scope: String?
    /// 以下都是伺服器有給才有；沒有就不顯示，不推算。
    /// 原始來源（例如 Notion 頁面）。
    public var source: MemorySource?
    /// 寫入或最後修改的 Agent。
    public var author: String?
    /// 透過哪個工具寫入（例如 save_memory）。
    public var tool: String?
    /// 被讀取／使用的次數。
    public var useCount: Int?
    public var lastUsedAt: Date?

    public init(id: String, memoryKey: String? = nil, title: String, visibility: MemoryVisibility?, revision: Int? = nil, updatedAt: Date? = nil, scope: String?,
                source: MemorySource? = nil, author: String? = nil, tool: String? = nil, useCount: Int? = nil, lastUsedAt: Date? = nil) {
        self.id = id
        self.memoryKey = memoryKey
        self.title = title
        self.visibility = visibility
        self.revision = revision
        self.updatedAt = updatedAt
        self.scope = scope
        self.source = source
        self.author = author
        self.tool = tool
        self.useCount = useCount
        self.lastUsedAt = lastUsedAt
    }

    init?(reader: JSONReader) {
        guard let id = reader.string("id", "memory_id") else { return nil }
        self.id = id
        memoryKey = reader.string("memory_key", "key")
        title = reader.string("title", "name", "label") ?? ""
        visibility = MemoryVisibility(raw: reader.string("visibility"))
        revision = reader.int("revision")
        updatedAt = reader.date("updated_at")
        scope = reader.string("scope", "group", "category")
        source = MemorySource.parse(reader)
        author = reader.string("updated_by", "created_by", "last_editor", "actor", "author", "agent")
        tool = reader.string("via", "tool", "via_tool", "source_tool", "created_via", "written_via")
        useCount = reader.int("use_count", "uses", "usage_count", "access_count", "read_count")
        lastUsedAt = reader.date("last_used_at", "last_accessed_at", "last_read_at")
    }

    /// 伺服器有沒有給來源、作者或工具資訊。
    public var hasProvenance: Bool {
        source != nil || author != nil || tool != nil || useCount != nil || lastUsedAt != nil
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return memoryKey ?? "未命名記憶"
    }
}

public struct MemoryLink: Sendable, Hashable, Identifiable {
    public var source: String
    public var target: String
    public var relation: MemoryRelation
    public var createdAt: Date?
    /// 伺服器明確標示的方向性；沒有就照 relation 的預設。
    public var directedOverride: Bool?

    public init(source: String, target: String, relation: MemoryRelation, createdAt: Date? = nil, directedOverride: Bool? = nil) {
        self.source = source
        self.target = target
        self.relation = relation
        self.createdAt = createdAt
        self.directedOverride = directedOverride
    }

    init?(reader: JSONReader) {
        func endpoint(_ keys: String...) -> String? {
            for key in keys {
                if let text = JSONReader.text(reader.object[key]) { return text }
                if let nested = JSONReader(reader.object[key]), let id = nested.string("id", "memory_id") { return id }
            }
            return nil
        }
        guard let source = endpoint("source", "source_id", "from", "source_memory_id"),
              let target = endpoint("target", "target_id", "to", "target_memory_id"),
              source != target
        else { return nil }
        self.source = source
        self.target = target
        relation = MemoryRelation(raw: reader.string("relation", "type", "kind"))
        createdAt = reader.date("created_at")
        if let bidirectional = reader.bool("bidirectional", "symmetric", "undirected") {
            directedOverride = !bidirectional
        } else {
            directedOverride = reader.bool("directed")
        }
    }

    public var isDirected: Bool {
        directedOverride ?? relation.isDirectedByDefault
    }

    /// 同一條關聯的 key：雙向關聯不分前後。
    public var id: String {
        if isDirected { return "\(relation.rawValue)|\(source)>\(target)" }
        let pair = [source, target].sorted()
        return "\(relation.rawValue)|\(pair[0])~\(pair[1])"
    }

    public func involves(_ memoryID: String) -> Bool {
        source == memoryID || target == memoryID
    }

    /// 另一端的記憶。
    public func other(than memoryID: String) -> String {
        source == memoryID ? target : source
    }
}

/// `memory_graph` 的回應。
public struct MemoryGraph: Decodable, Sendable, Equatable {
    public var nodes: [MemoryGraphNode]
    public var groups: [MemoryScopeGroup]
    public var links: [MemoryLink]
    public var total: Int?
    /// 超過上限（500 筆）時伺服器只回一部分。
    public var truncated: Bool
    public var includePrivate: Bool?
    public var skippedItemCount: Int
    /// 端點不在這次節點裡的關聯（被篩選或截斷），不畫。
    public var hiddenLinkCount: Int

    public static let nodeLimit = 500

    public init(nodes: [MemoryGraphNode], groups: [MemoryScopeGroup], links: [MemoryLink], total: Int?, truncated: Bool,
                includePrivate: Bool?, skippedItemCount: Int = 0) {
        var seen = Set<String>()
        self.nodes = nodes.filter { seen.insert($0.id).inserted }
        self.groups = groups
        self.total = total
        self.truncated = truncated
        self.includePrivate = includePrivate
        self.skippedItemCount = skippedItemCount
        let (kept, hidden) = Self.validLinks(links, nodeIDs: seen)
        self.links = kept
        hiddenLinkCount = hidden
    }

    public init(from decoder: any Decoder) throws {
        let root = try JSONReader.root(from: decoder, expecting: "memory graph")
        guard let rawNodes = root.array("nodes") else {
            throw DecodingError.keyNotFound(DynamicKey("nodes"), .init(codingPath: decoder.codingPath, debugDescription: "nodes missing"))
        }
        var skipped = 0
        var nodes: [MemoryGraphNode] = []
        for item in rawNodes {
            if let node = JSONReader(item).flatMap(MemoryGraphNode.init(reader:)) {
                nodes.append(node)
            } else {
                skipped += 1
            }
        }
        var links: [MemoryLink] = []
        for item in root.array("links", "edges") ?? [] {
            if let link = JSONReader(item).flatMap(MemoryLink.init(reader:)) {
                links.append(link)
            } else {
                skipped += 1
            }
        }
        self.init(
            nodes: nodes,
            groups: MemoryScopeGroup.list(from: root.value("groups", "scopes")),
            links: links,
            total: root.int("total", "count"),
            truncated: root.bool("truncated") ?? false,
            includePrivate: root.bool("include_private"),
            skippedItemCount: skipped
        )
    }

    static func validLinks(_ links: [MemoryLink], nodeIDs: Set<String>) -> ([MemoryLink], Int) {
        var seen = Set<String>()
        var kept: [MemoryLink] = []
        var hidden = 0
        for link in links {
            guard nodeIDs.contains(link.source), nodeIDs.contains(link.target) else {
                hidden += 1
                continue
            }
            if seen.insert(link.id).inserted { kept.append(link) }
        }
        return (kept, hidden)
    }

    public func node(id: String) -> MemoryGraphNode? {
        nodes.first { $0.id == id }
    }

    public func links(involving memoryID: String) -> [MemoryLink] {
        links.filter { $0.involves(memoryID) }
    }

    public func group(scope: String) -> MemoryScopeGroup? {
        groups.first { $0.scope == scope }
    }

    /// 這份圖譜裡出現的關聯種類（固定順序：App 支援的四種在前）。
    public var relationKinds: [MemoryRelation] {
        var seen = Set<String>()
        var result: [MemoryRelation] = []
        for relation in MemoryRelation.supported + links.map(\.relation) where links.contains(where: { $0.relation == relation }) {
            if seen.insert(relation.rawValue).inserted { result.append(relation) }
        }
        return result
    }

    /// 只留指定種類的關聯（節點不變）。nil 代表全部。只影響畫面，不改伺服器資料。
    public func keepingRelations(_ kinds: Set<String>?) -> MemoryGraph {
        guard let kinds else { return self }
        var copy = self
        copy.links = links.filter { kinds.contains($0.relation.rawValue) }
        return copy
    }

    /// 某筆記憶各種關聯的數量。
    public func relationCounts(for memoryID: String) -> [(relation: MemoryRelation, count: Int)] {
        var counts: [String: (MemoryRelation, Int)] = [:]
        var order: [String] = []
        for link in links where link.involves(memoryID) {
            let key = link.relation.rawValue
            if counts[key] == nil { order.append(key) }
            counts[key, default: (link.relation, 0)].1 += 1
        }
        return order.compactMap { counts[$0] }.map { (relation: $0.0, count: $0.1) }
    }
}

/// `memory_graph` 的查詢條件。預設不含私人記憶。
public struct MemoryGraphQuery: Sendable, Hashable {
    public var includePrivate: Bool
    public var query: String
    public var scope: String?
    public var visibility: MemoryVisibility?
    public var libraryID: String?

    public init(includePrivate: Bool = false, query: String = "", scope: String? = nil, visibility: MemoryVisibility? = nil,
                libraryID: String? = nil) {
        self.libraryID = libraryID
        self.includePrivate = includePrivate
        self.query = query
        self.scope = scope
        self.visibility = visibility
    }

    /// 選了「只看私人」時一定要包含私人記憶。
    public var effectiveIncludePrivate: Bool {
        includePrivate || visibility == .private
    }

    public var arguments: [String: JSONValue] {
        var args: [String: JSONValue] = ["include_private": .bool(effectiveIncludePrivate)]
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { args["query"] = .string(trimmed) }
        if let scope, !scope.isEmpty { args["scope"] = .string(scope) }
        if let visibility { args["visibility"] = .string(visibility.rawValue) }
        if let libraryID { args["library_id"] = .string(libraryID) }
        return args
    }

    public var isFiltered: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || scope != nil || visibility != nil || libraryID != nil
    }
}

/// 建立或移除關聯。
public struct MemoryLinkRequest: Sendable, Hashable {
    public var source: String
    public var target: String
    public var relation: MemoryRelation

    public init(source: String, target: String, relation: MemoryRelation) {
        self.source = source
        self.target = target
        self.relation = relation
    }

    public init(link: MemoryLink) {
        self.init(source: link.source, target: link.target, relation: link.relation)
    }

    public var arguments: [String: JSONValue] {
        ["source": .string(source), "target": .string(target), "relation": .string(relation.rawValue)]
    }

    public func validationIssue(isRemoval: Bool = false) -> String? {
        if source.isEmpty || target.isEmpty { return "缺少記憶 ID。" }
        if source == target { return "不能把記憶關聯到自己。" }
        if !isRemoval, !MemoryRelation.supported.contains(relation) { return "不支援這種關聯。" }
        return nil
    }
}
