import Foundation

/// 把圖譜回應變成要畫的節點與連線：記憶節點、每個分類一個中心節點、
/// 「分類連線」（前端依 scope 產生）與「關聯連線」（伺服器的 links）分開，不混為一談。
public struct MemoryGraphScene: Sendable {
    public enum Kind: Sendable, Hashable {
        case memory(MemoryGraphNode)
        case hub(scope: String, title: String, shownCount: Int, serverCount: Int?)
    }

    public struct Node: Sendable, Identifiable {
        /// `memory:<id>` 或 `hub:<scope>`。
        public var id: String
        public var kind: Kind
        /// 分類的顏色序號；沒有分類的記憶是 nil。
        public var groupIndex: Int?
        public var radius: Double

        public var memory: MemoryGraphNode? {
            if case .memory(let node) = kind { return node }
            return nil
        }

        public var isHub: Bool {
            if case .hub = kind { return true }
            return false
        }

        public var label: String {
            switch kind {
            case .memory(let node): return node.displayTitle
            case .hub(_, let title, _, _): return title
            }
        }
    }

    public enum EdgeKind: Sendable, Hashable {
        /// 記憶 → 所屬分類中心。只表示同分類，不是關聯。
        case category
        case relation(MemoryLink)
    }

    public struct Edge: Sendable {
        public var source: Int
        public var target: Int
        public var kind: EdgeKind

        public var link: MemoryLink? {
            if case .relation(let link) = kind { return link }
            return nil
        }
    }

    public struct Group: Sendable, Identifiable, Hashable {
        public var scope: String
        public var title: String
        public var shownCount: Int
        public var serverCount: Int?
        public var colorIndex: Int
        public var id: String { scope }
    }

    public let nodes: [Node]
    public let edges: [Edge]
    public let groups: [Group]
    public let memoryIndex: [String: Int]
    public let hubIndex: [String: Int]
    /// 每個節點的關聯鄰居（不含分類連線）。
    private let relationNeighbors: [Int: Set<Int>]

    public static let memoryRadius: Double = 7
    public static let relationDistance: Double = 70
    public static let categoryDistance: Double = 46

    public init(graph: MemoryGraph) {
        // 有節點的分類，依顯示筆數多寡排序，決定顏色。
        var shown: [String: Int] = [:]
        for node in graph.nodes {
            if let scope = node.scope, !scope.isEmpty { shown[scope, default: 0] += 1 }
        }
        let ordered = shown.keys.sorted { lhs, rhs in
            if shown[lhs]! != shown[rhs]! { return shown[lhs]! > shown[rhs]! }
            return lhs < rhs
        }
        let groups = ordered.enumerated().map { index, scope in
            let server = graph.group(scope: scope)
            return Group(scope: scope, title: server?.displayTitle ?? scope, shownCount: shown[scope] ?? 0, serverCount: server?.count, colorIndex: index)
        }
        let colorByScope = Dictionary(uniqueKeysWithValues: groups.map { ($0.scope, $0.colorIndex) })

        var nodes: [Node] = []
        var hubIndex: [String: Int] = [:]
        for group in groups {
            hubIndex[group.scope] = nodes.count
            let radius = min(26, 12 + Double(group.shownCount).squareRoot() * 2)
            nodes.append(Node(
                id: "hub:\(group.scope)",
                kind: .hub(scope: group.scope, title: group.title, shownCount: group.shownCount, serverCount: group.serverCount),
                groupIndex: group.colorIndex,
                radius: radius
            ))
        }
        var memoryIndex: [String: Int] = [:]
        for node in graph.nodes {
            memoryIndex[node.id] = nodes.count
            nodes.append(Node(
                id: "memory:\(node.id)",
                kind: .memory(node),
                groupIndex: node.scope.flatMap { colorByScope[$0] },
                radius: Self.memoryRadius
            ))
        }

        var edges: [Edge] = []
        for node in graph.nodes {
            guard let scope = node.scope, let hub = hubIndex[scope], let index = memoryIndex[node.id] else { continue }
            edges.append(Edge(source: index, target: hub, kind: .category))
        }
        var neighbors: [Int: Set<Int>] = [:]
        for link in graph.links {
            guard let s = memoryIndex[link.source], let t = memoryIndex[link.target] else { continue }
            edges.append(Edge(source: s, target: t, kind: .relation(link)))
            neighbors[s, default: []].insert(t)
            neighbors[t, default: []].insert(s)
        }

        self.nodes = nodes
        self.edges = edges
        self.groups = groups
        self.memoryIndex = memoryIndex
        self.hubIndex = hubIndex
        relationNeighbors = neighbors
    }

    /// 聚焦某個節點時要亮起來的：自己、有關聯的記憶、自己的分類中心（但不含同分類的其他記憶）。
    public func focusSet(for index: Int) -> Set<Int> {
        var set: Set<Int> = [index]
        guard nodes.indices.contains(index) else { return set }
        switch nodes[index].kind {
        case .memory(let node):
            set.formUnion(relationNeighbors[index] ?? [])
            if let scope = node.scope, let hub = hubIndex[scope] { set.insert(hub) }
        case .hub(let scope, _, _, _):
            for memory in memoryIndex.values where nodes[memory].memory?.scope == scope {
                set.insert(memory)
            }
        }
        return set
    }

    /// 有關聯的鄰居（不含分類）。
    public func relationNeighbors(of index: Int) -> Set<Int> {
        relationNeighbors[index] ?? []
    }

    /// 佈局用的彈簧：關聯拉得比較緊，分類連線比較鬆。
    public var layoutEdges: [ForceLayout.Edge] {
        edges.map { edge in
            switch edge.kind {
            case .category:
                return ForceLayout.Edge(source: edge.source, target: edge.target, distance: Self.categoryDistance + nodes[edge.target].radius, strength: 0.32)
            case .relation:
                return ForceLayout.Edge(source: edge.source, target: edge.target, distance: Self.relationDistance, strength: 0.55)
            }
        }
    }

    /// 分類中心推得比較開，讓各群分開。
    public var chargeScale: [Double] {
        nodes.map { $0.isHub ? 6 : 1 }
    }

    /// 初始位置：分類中心排成一圈，記憶依穩定雜湊散在自己的中心旁邊；沒有分類的放在中間。
    /// `previous`：重新讀取時沿用舊位置，畫面不會整個跳掉。
    public func initialPositions(previous: [String: ForceLayout.Point] = [:]) -> [ForceLayout.Point] {
        let hubCount = max(groups.count, 1)
        let ring = groups.count <= 1 ? 0 : 90 + 34 * Double(hubCount)
        var hubPositions: [String: ForceLayout.Point] = [:]
        for (order, group) in groups.enumerated() {
            let angle = Double(order) / Double(hubCount) * 2 * .pi - .pi / 2
            hubPositions[group.scope] = ForceLayout.Point(x: cos(angle) * ring, y: sin(angle) * ring)
        }
        var orphanOrder = 0
        return nodes.map { node in
            if let kept = previous[node.id] { return kept }
            switch node.kind {
            case .hub(let scope, _, _, _):
                return hubPositions[scope] ?? ForceLayout.Point(x: 0, y: 0)
            case .memory(let memory):
                let unit = StableHash.unit(memory.id)
                let angle = unit * 2 * .pi
                if let scope = memory.scope, let center = hubPositions[scope] {
                    let distance = 30 + StableHash.unit(memory.id + "#r") * 50
                    return ForceLayout.Point(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
                }
                orphanOrder += 1
                // 黃金角螺旋，散在中間。
                let r = 14 * Double(orphanOrder).squareRoot()
                let a = Double(orphanOrder) * 2.399_963
                return ForceLayout.Point(x: cos(a) * r, y: sin(a) * r)
            }
        }
    }

    public func makeLayout(previous: [String: ForceLayout.Point] = [:], config: ForceLayout.Config = .init()) -> ForceLayout {
        ForceLayout(
            positions: initialPositions(previous: previous),
            radii: nodes.map(\.radius),
            chargeScale: chargeScale,
            edges: layoutEdges,
            config: config
        )
    }

    public var relationCount: Int {
        edges.reduce(0) { $0 + ($1.link == nil ? 0 : 1) }
    }
}
