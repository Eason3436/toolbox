import Foundation

/// 路網上的最短時間路徑（Dijkstra，有距離與時間上限）。
/// 一個 Router 重複使用同一組陣列，不要跨執行緒共用。
public final class Router {
    public let network: RoadNetwork
    private var cost: [Float]
    private var secs: [Float]
    private var meters: [Float]
    private var parent: [Int32]
    private var stamp: [UInt32]
    private var done: [UInt32]
    private var round: UInt32 = 0
    private var heap = MinHeap()

    /// 往回這麼多公尺以內視為原地不動（雜訊、塞車停等），不繞一圈回來。
    public var backtrackTolerance = 18.0
    /// 步行可以在路中間迴轉。
    public var allowsMidEdgeUTurn: Bool
    /// 找路的成本：0 = 只看預估時間，1 = 只看距離。稀疏定位點之間用混合，避免為了快一點繞遠路。
    public var distanceWeight: Float = 0.8
    private let referenceSpeed: Float = 10
    /// 各道路類型的成本倍數（`RoadClass.rawValue` 為索引）；無限大 = 不能走。
    /// 軌道用：例如捷運偏好 subway，不能走到高鐵軌道上。
    public private(set) var classWeights = [Float](repeating: 1, count: RoadClass.allCases.count)
    /// 能走的類型（候選位置也只找這些）。
    public private(set) var allowed: RoadClass.Mask = .all

    /// 設定能走的類型與偏好；nil = 全部都能走、沒有偏好。
    public func setClassWeights(_ weights: [RoadClass: Float]?) {
        guard let weights else {
            classWeights = [Float](repeating: 1, count: RoadClass.allCases.count)
            allowed = .all
            return
        }
        classWeights = RoadClass.allCases.map { weights[$0] ?? .infinity }
        allowed = RoadClass.Mask(weights.keys)
    }

    @inline(__always) private func weight(_ e: RoadNetwork.Edge) -> Float {
        (e.seconds * (1 - distanceWeight) + e.length / referenceSpeed * distanceWeight) * classWeights[Int(e.roadClass.rawValue)]
    }

    public init(network: RoadNetwork) {
        self.network = network
        let n = network.nodeCount
        cost = [Float](repeating: 0, count: n)
        secs = [Float](repeating: 0, count: n)
        meters = [Float](repeating: 0, count: n)
        parent = [Int32](repeating: -1, count: n)
        stamp = [UInt32](repeating: 0, count: n)
        done = [UInt32](repeating: 0, count: n)
        allowsMidEdgeUTurn = network.profile == .foot
    }

    public struct Reach: Sendable {
        /// 依道路預估速度的秒數
        public var seconds: Double
        public var meters: Double
    }

    /// 同一條邊（或步行迴轉）上的直接移動。
    private func direct(_ a: EdgePosition, _ b: EdgePosition) -> Reach? {
        let ea = network.edges[Int(a.edge)]
        if a.edge == b.edge {
            let delta = (b.fraction - a.fraction) * Double(ea.length)
            if delta >= 0 { return Reach(seconds: Double(ea.seconds) * (b.fraction - a.fraction), meters: delta) }
            if -delta <= backtrackTolerance || allowsMidEdgeUTurn { return Reach(seconds: allowsMidEdgeUTurn ? -delta / (Double(ea.length) / Double(ea.seconds)) : 0, meters: allowsMidEdgeUTurn ? -delta : 0) }
            return nil
        }
        if ea.twin == b.edge {
            // 反方向同一段：b 在 a 的座標系是 1 - fb
            let fb = 1 - b.fraction
            let delta = abs(fb - a.fraction) * Double(ea.length)
            if allowsMidEdgeUTurn { return Reach(seconds: delta / (Double(ea.length) / Double(ea.seconds)), meters: delta) }
            if delta <= backtrackTolerance { return Reach(seconds: 0, meters: 0) }
        }
        return nil
    }

    /// 從 a 到每個 b 的路程；到不了（或超過上限）是 nil。
    public func reach(from a: EdgePosition, to targets: [EdgePosition], maxSeconds: Double, maxMeters: Double) -> [Reach?] {
        var result = [Reach?](repeating: nil, count: targets.count)
        var wanted: [Int32: [Int]] = [:]
        for (i, b) in targets.enumerated() {
            if let d = direct(a, b) { result[i] = d }
            // 也可能繞出去再回來更合理（例如同一條邊但往回很多）——只有 direct 不成立才找。
            if result[i] == nil { wanted[network.edges[Int(b.edge)].from, default: []].append(i) }
        }
        guard !wanted.isEmpty else { return result }
        run(from: a, maxSeconds: maxSeconds, maxMeters: maxMeters, stopWhen: { node in
            guard let list = wanted[node] else { return false }
            for i in list {
                let b = targets[i], e = network.edges[Int(b.edge)]
                let s = Double(self.secs[Int(node)]) + Double(e.seconds) * b.fraction
                let m = Double(self.meters[Int(node)]) + Double(e.length) * b.fraction
                if s <= maxSeconds, m <= maxMeters { result[i] = Reach(seconds: s, meters: m) }
            }
            wanted[node] = nil
            return wanted.isEmpty
        })
        return result
    }

    /// 完整路徑。
    public func path(from a: EdgePosition, to b: EdgePosition, maxSeconds: Double, maxMeters: Double) -> RoutePath? {
        let pa = network.coordinate(of: a), pb = network.coordinate(of: b)
        if let d = direct(a, b) {
            return RoutePath(coordinates: [pa, pb], cumulativeSeconds: [0, d.seconds], cumulativeMeters: [0, d.meters], edges: [a.edge])
        }
        let target = network.edges[Int(b.edge)].from
        var found = false
        run(from: a, maxSeconds: maxSeconds, maxMeters: maxMeters, stopWhen: { node in
            if node == target { found = true; return true }
            return false
        })
        guard found else { return nil }
        // 往回找邊
        var chain: [Int32] = []
        var node = target
        let start = network.edges[Int(a.edge)].to
        while node != start {
            let e = parent[Int(node)]
            guard e >= 0 else { return nil }
            chain.append(e)
            node = network.edges[Int(e)].from
        }
        chain.reverse()
        let ea = network.edges[Int(a.edge)], eb = network.edges[Int(b.edge)]
        var coords = [pa, network.coordinates[Int(ea.to)]]
        var secs = [0, Double(ea.seconds) * (1 - a.fraction)]
        var dist = [0, Double(ea.length) * (1 - a.fraction)]
        for e in chain {
            let edge = network.edges[Int(e)]
            coords.append(network.coordinates[Int(edge.to)])
            secs.append(secs.last! + Double(edge.seconds))
            dist.append(dist.last! + Double(edge.length))
        }
        coords.append(pb)
        secs.append(secs.last! + Double(eb.seconds) * b.fraction)
        dist.append(dist.last! + Double(eb.length) * b.fraction)
        return RoutePath(coordinates: coords, cumulativeSeconds: secs, cumulativeMeters: dist, edges: [a.edge] + chain + [b.edge])
    }

    private func run(from a: EdgePosition, maxSeconds: Double, maxMeters: Double, stopWhen: (Int32) -> Bool) {
        round &+= 1
        if round == 0 { stamp = stamp.map { _ in 0 }; done = done.map { _ in 0 }; round = 1 }
        heap.removeAll()
        let ea = network.edges[Int(a.edge)]
        let s = ea.to
        stamp[Int(s)] = round
        cost[Int(s)] = weight(ea) * Float(1 - a.fraction)
        secs[Int(s)] = ea.seconds * Float(1 - a.fraction)
        meters[Int(s)] = ea.length * Float(1 - a.fraction)
        parent[Int(s)] = -1
        heap.push(cost[Int(s)], s)
        while let (c, u) = heap.pop() {
            let ui = Int(u)
            if done[ui] == round || c > cost[ui] { continue }
            done[ui] = round
            if stopWhen(u) { return }
            if Double(secs[ui]) > maxSeconds || Double(meters[ui]) > maxMeters { continue }
            for e in network.outgoing(u) {
                let edge = network.edges[Int(e)]
                let v = Int(edge.to)
                let w = weight(edge)
                guard w.isFinite else { continue }
                let nc = c + w
                if stamp[v] != round || nc < cost[v] {
                    stamp[v] = round
                    cost[v] = nc
                    secs[v] = secs[ui] + edge.seconds
                    meters[v] = meters[ui] + edge.length
                    parent[v] = e
                    heap.push(nc, Int32(v))
                }
            }
        }
    }
}

/// 一段路徑：座標與累計的預估秒數、公尺。
public struct RoutePath: Sendable, Hashable {
    public var coordinates: [Coordinate]
    public var cumulativeSeconds: [Double]
    public var cumulativeMeters: [Double]
    public var edges: [Int32]

    public var seconds: Double { cumulativeSeconds.last ?? 0 }
    public var meters: Double { cumulativeMeters.last ?? 0 }
}

struct MinHeap {
    private var keys: [Float] = []
    private var values: [Int32] = []

    mutating func removeAll() { keys.removeAll(keepingCapacity: true); values.removeAll(keepingCapacity: true) }

    mutating func push(_ k: Float, _ v: Int32) {
        keys.append(k); values.append(v)
        var i = keys.count - 1
        while i > 0 {
            let p = (i - 1) / 2
            if keys[p] <= keys[i] { break }
            keys.swapAt(p, i); values.swapAt(p, i)
            i = p
        }
    }

    mutating func pop() -> (Float, Int32)? {
        guard let k = keys.first, let v = values.first else { return nil }
        let lastK = keys.removeLast(), lastV = values.removeLast()
        if !keys.isEmpty {
            keys[0] = lastK; values[0] = lastV
            var i = 0
            let n = keys.count
            while true {
                let l = 2 * i + 1, r = l + 1
                var m = i
                if l < n && keys[l] < keys[m] { m = l }
                if r < n && keys[r] < keys[m] { m = r }
                if m == i { break }
                keys.swapAt(m, i); values.swapAt(m, i)
                i = m
            }
        }
        return (k, v)
    }
}
