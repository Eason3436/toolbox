import Foundation

/// 記憶面板（Memory Panel）：把已載入的記憶依分類（scope）分組。
/// 分類的順序跟伺服器給的分類清單一樣；伺服器有給該分類的總數就一起帶著（畫面標明「已載入 n／共 m」）。
public struct MemoryPanelSection: Sendable, Hashable, Identifiable {
    /// nil＝沒有分類。
    public var scope: String?
    public var title: String
    public var memories: [MemoryRecord]
    /// 伺服器說這個分類總共幾筆；沒說是 nil。
    public var serverCount: Int?

    public init(scope: String?, title: String, memories: [MemoryRecord], serverCount: Int? = nil) {
        self.scope = scope
        self.title = title
        self.memories = memories
        self.serverCount = serverCount
    }

    public var id: String { scope ?? "\u{0}unscoped" }

    /// 伺服器的總數比已載入的多（還有沒載入的）。
    public var hasMoreOnServer: Bool {
        guard let serverCount else { return false }
        return serverCount > memories.count
    }
}

public enum MemoryPanel {
    /// 依分類分組。`title` 把 scope 轉成顯示名稱（伺服器的分類標題優先）。
    /// 分組內新的在前；沒有更新時間的放最後。沒有分類的放最後一組。
    public static func sections(
        _ records: [MemoryRecord],
        groups: [MemoryScopeGroup],
        title: (String) -> String
    ) -> [MemoryPanelSection] {
        var buckets: [String: [MemoryRecord]] = [:]
        var unscoped: [MemoryRecord] = []
        var seen = Set<String>()
        for record in records where seen.insert(record.id).inserted {
            if let scope = record.scope, !scope.trimmingCharacters(in: .whitespaces).isEmpty {
                buckets[scope, default: []].append(record)
            } else {
                unscoped.append(record)
            }
        }
        var order: [String] = []
        for group in groups where buckets[group.scope] != nil && !order.contains(group.scope) {
            order.append(group.scope)
        }
        for scope in buckets.keys.sorted() where !order.contains(scope) {
            order.append(scope)
        }
        var result = order.map { scope in
            MemoryPanelSection(
                scope: scope,
                title: title(scope),
                memories: newestFirst(buckets[scope] ?? []),
                serverCount: groups.first { $0.scope == scope }?.count
            )
        }
        if !unscoped.isEmpty {
            result.append(MemoryPanelSection(scope: nil, title: "未分類", memories: newestFirst(unscoped)))
        }
        return result
    }

    /// 分類標籤列：伺服器分類（含數量）＋已載入但伺服器沒列出的分類。
    public static func chips(groups: [MemoryScopeGroup], loaded records: [MemoryRecord]) -> [MemoryScopeGroup] {
        var result = groups
        var known = Set(groups.map(\.scope))
        for scope in records.compactMap(\.scope).sorted() where !scope.isEmpty && known.insert(scope).inserted {
            result.append(MemoryScopeGroup(scope: scope))
        }
        return result
    }

    static func newestFirst(_ records: [MemoryRecord]) -> [MemoryRecord] {
        records.enumerated().sorted { lhs, rhs in
            switch (lhs.element.updatedAt, rhs.element.updatedAt) {
            case let (l?, r?) where l != r: return l > r
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }
}
