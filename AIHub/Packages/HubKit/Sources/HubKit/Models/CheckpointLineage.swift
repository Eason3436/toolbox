import Foundation

/// 版本／檢查點的線圖（Agent Checkpoints）。
/// 只有伺服器明確給了上一版（parent_revision）才畫分支；一個都沒給時就是一條直線，不從版本號推測分支。
public struct CheckpointLineage: Sendable, Hashable {
    public struct Node: Sendable, Hashable {
        public var revision: Int
        /// 伺服器給的上一版；沒給是 nil。
        public var parent: Int?

        public init(revision: Int, parent: Int?) {
            self.revision = revision
            self.parent = parent
        }
    }

    public struct Entry: Sendable, Hashable, Identifiable {
        public var revision: Int
        public var parent: Int?
        /// 第幾條線；0 是從最新版往回走的主線。
        public var lane: Int
        /// 在最新版往回走的路上。
        public var isOnHeadPath: Bool
        /// 有兩個以上的版本從這一版接下去。
        public var isBranchPoint: Bool
        /// 上一版不在這份清單裡（清單被截斷，或伺服器沒列）。
        public var parentIsMissing: Bool
        /// 畫這一列時，從上方（較新的列）進來的線。
        public var lanesAbove: [Int]
        /// 往下方（較舊的列）繼續的線。
        public var lanesBelow: [Int]
        /// 從其他線匯進這一版的線（分支的起點）。
        public var joiningLanes: [Int]

        public var id: Int { revision }
    }

    /// 新的在前。
    public var entries: [Entry]
    public var head: Int?
    public var hasExplicitParents: Bool
    public var laneCount: Int

    public var hasBranches: Bool { laneCount > 1 }

    public init(_ nodes: [Node]) {
        var unique: [Int: Node] = [:]
        for node in nodes where unique[node.revision] == nil { unique[node.revision] = node }
        let ordered = unique.values.sorted { $0.revision > $1.revision }
        let revisions = Set(ordered.map(\.revision))
        head = ordered.first?.revision
        hasExplicitParents = ordered.contains { $0.parent != nil }

        guard hasExplicitParents else {
            // 沒有任何上一版資料：照版本號排成一條線，不畫分支。
            entries = ordered.enumerated().map { index, node in
                Entry(
                    revision: node.revision, parent: nil, lane: 0, isOnHeadPath: true, isBranchPoint: false, parentIsMissing: false,
                    lanesAbove: index == 0 ? [] : [0], lanesBelow: index == ordered.count - 1 ? [] : [0], joiningLanes: []
                )
            }
            laneCount = ordered.isEmpty ? 0 : 1
            return
        }

        // 從最新版沿著 parent 往回走的主線。
        var headPath = Set<Int>()
        var cursor = head
        while let revision = cursor, headPath.insert(revision).inserted {
            cursor = unique[revision]?.parent.flatMap { revisions.contains($0) ? $0 : nil }
        }

        // 每條線在等哪一版（像 git log --graph）。
        var expecting: [Int?] = []
        var result: [Entry] = []
        var maxLane = 0
        for node in ordered {
            let above = expecting.enumerated().compactMap { $0.element == nil ? nil : $0.offset }
            let waiting = expecting.enumerated().compactMap { $0.element == node.revision ? $0.offset : nil }
            let lane: Int
            if let first = waiting.first {
                lane = first
            } else if let free = expecting.firstIndex(where: { $0 == nil }) {
                lane = free
            } else {
                lane = expecting.count
                expecting.append(nil)
            }
            for other in waiting.dropFirst() { expecting[other] = nil }
            let parentInList = node.parent.flatMap { revisions.contains($0) ? $0 : nil }
            expecting[lane] = parentInList
            while let last = expecting.last, last == nil { expecting.removeLast() }
            let below = expecting.enumerated().compactMap { $0.element == nil ? nil : $0.offset }
            maxLane = max(maxLane, lane)
            result.append(Entry(
                revision: node.revision,
                parent: node.parent,
                lane: lane,
                isOnHeadPath: headPath.contains(node.revision),
                isBranchPoint: waiting.count > 1,
                parentIsMissing: node.parent != nil && parentInList == nil,
                lanesAbove: above,
                lanesBelow: below,
                joiningLanes: Array(waiting.dropFirst())
            ))
        }
        entries = result
        laneCount = ordered.isEmpty ? 0 : maxLane + 1
    }

    public func entry(_ revision: Int) -> Entry? {
        entries.first { $0.revision == revision }
    }

    /// 跟哪一版比較最合理：有上一版就跟上一版，否則跟清單裡較舊的下一版。
    public func comparisonBase(for revision: Int) -> Int? {
        guard let index = entries.firstIndex(where: { $0.revision == revision }) else { return nil }
        let entry = entries[index]
        if let parent = entry.parent, entries.contains(where: { $0.revision == parent }) { return parent }
        return index + 1 < entries.count ? entries[index + 1].revision : nil
    }
}

extension CheckpointLineage {
    /// 工作區版本（版本歷史有 parent_revision）。
    public init(workspaceVersions versions: [VersionSummary]) {
        self.init(versions.map { Node(revision: $0.revision, parent: $0.parentRevision) })
    }
}
