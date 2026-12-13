import Foundation

/// 力導向佈局（類似 d3-force）：節點互斥、連線像彈簧、輕微拉回中心、碰撞不重疊。
/// 純計算、沒有隨機數（初始位置與重疊時的微調都可重現），可以在測試裡跑。
public struct ForceLayout: Sendable {
    public struct Point: Sendable, Hashable {
        public var x: Double
        public var y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    public struct Edge: Sendable, Hashable {
        public var source: Int
        public var target: Int
        /// 彈簧的自然長度。
        public var distance: Double
        /// 0…1，越大越緊。
        public var strength: Double

        public init(source: Int, target: Int, distance: Double, strength: Double) {
            self.source = source
            self.target = target
            self.distance = distance
            self.strength = strength
        }
    }

    public struct Config: Sendable {
        /// 互斥力（負數＝互相推開）。
        public var charge: Double = -70
        /// 超過這個距離就不算互斥。
        public var chargeDistanceMax: Double = 520
        public var centerStrength: Double = 0.035
        public var velocityDecay: Double = 0.42
        public var alphaMin: Double = 0.002
        /// 約 300 步從 1 降到 alphaMin。
        public var alphaDecay: Double = 1 - pow(0.002, 1.0 / 300)
        public var collisionPadding: Double = 3

        public init() {}
    }

    public private(set) var positions: [Point]
    private var velocities: [Point]
    public let radii: [Double]
    /// 每個節點的互斥力倍數（分類中心推得比較開）。
    private let chargeScale: [Double]
    public let edges: [Edge]
    private let bias: [Double]
    public var config: Config
    public private(set) var alpha: Double = 1
    public var alphaTarget: Double = 0
    /// 拖曳中的節點固定在手指的位置。
    private var pinned: [Int: Point] = [:]
    public private(set) var tickCount = 0

    public init(positions: [Point], radii: [Double], chargeScale: [Double]? = nil, edges: [Edge], config: Config = Config()) {
        precondition(positions.count == radii.count, "positions 與 radii 數量要一樣")
        self.positions = positions
        velocities = Array(repeating: Point(x: 0, y: 0), count: positions.count)
        self.radii = radii
        self.chargeScale = chargeScale ?? Array(repeating: 1, count: positions.count)
        let count = positions.count
        let valid = edges.filter { $0.source != $0.target && $0.source < count && $0.target < count && $0.source >= 0 && $0.target >= 0 }
        self.edges = valid
        var degree = Array(repeating: 0, count: count)
        for edge in valid {
            degree[edge.source] += 1
            degree[edge.target] += 1
        }
        bias = valid.map { edge in
            let s = Double(degree[edge.source]), t = Double(degree[edge.target])
            return s / (s + t)
        }
        self.config = config
    }

    public var count: Int { positions.count }

    /// 已經停下來（不用再畫動畫）。
    public var isSettled: Bool {
        alpha < config.alphaMin && alphaTarget < config.alphaMin && pinned.isEmpty
    }

    /// 重新加熱（拖曳、資料變了）。
    public mutating func reheat(_ value: Double = 0.3) {
        alpha = max(alpha, value)
    }

    public mutating func pin(_ index: Int, at point: Point) {
        guard positions.indices.contains(index) else { return }
        pinned[index] = point
        positions[index] = point
        velocities[index] = Point(x: 0, y: 0)
    }

    public mutating func unpin(_ index: Int) {
        pinned[index] = nil
    }

    public func isPinned(_ index: Int) -> Bool {
        pinned[index] != nil
    }

    /// 直接移動節點（減少動態效果時拖曳用，不跑模擬）。
    public mutating func move(_ index: Int, to point: Point) {
        guard positions.indices.contains(index) else { return }
        positions[index] = point
        velocities[index] = Point(x: 0, y: 0)
    }

    /// 跑到停下來或到上限步數（減少動態效果時一次算完）。
    public mutating func settle(maxTicks: Int = 400) {
        var ticks = 0
        while !isSettled, ticks < maxTicks {
            tick()
            ticks += 1
        }
    }

    public mutating func tick() {
        let n = positions.count
        guard n > 0 else { return }
        alpha += (alphaTarget - alpha) * config.alphaDecay
        tickCount += 1

        // 互斥＋碰撞（O(n²)；最多約 520 個節點，每步不到 15 萬對）。
        let maxDistance2 = config.chargeDistanceMax * config.chargeDistanceMax
        for i in 0..<n {
            let pi = positions[i]
            for j in (i + 1)..<n {
                var dx = positions[j].x - pi.x
                var dy = positions[j].y - pi.y
                var d2 = dx * dx + dy * dy
                if d2 < 1e-6 {
                    // 完全重疊：依索引推開，結果可重現。
                    let angle = Double((i * 7919 + j * 104_729) % 360) * .pi / 180
                    dx = cos(angle) * 0.5
                    dy = sin(angle) * 0.5
                    d2 = dx * dx + dy * dy
                }
                if d2 < maxDistance2 {
                    let strength = config.charge * (chargeScale[i] + chargeScale[j]) * 0.5
                    let w = strength * alpha / max(d2, 1)
                    velocities[i].x += dx * w
                    velocities[i].y += dy * w
                    velocities[j].x -= dx * w
                    velocities[j].y -= dy * w
                }
                let minDistance = radii[i] + radii[j] + config.collisionPadding
                if d2 < minDistance * minDistance {
                    let distance = d2.squareRoot()
                    let overlap = (minDistance - distance) / distance * 0.5
                    velocities[i].x -= dx * overlap * 0.5
                    velocities[i].y -= dy * overlap * 0.5
                    velocities[j].x += dx * overlap * 0.5
                    velocities[j].y += dy * overlap * 0.5
                }
            }
        }

        // 連線（彈簧）
        for (index, edge) in edges.enumerated() {
            let s = edge.source, t = edge.target
            var dx = positions[t].x + velocities[t].x - positions[s].x - velocities[s].x
            var dy = positions[t].y + velocities[t].y - positions[s].y - velocities[s].y
            var length = (dx * dx + dy * dy).squareRoot()
            if length < 1e-6 { length = 1e-6 }
            let l = (length - edge.distance) / length * alpha * edge.strength
            dx *= l
            dy *= l
            let b = bias[index]
            velocities[t].x -= dx * b
            velocities[t].y -= dy * b
            velocities[s].x += dx * (1 - b)
            velocities[s].y += dy * (1 - b)
        }

        // 拉回中心，避免沒有連線的節點飄走。
        for i in 0..<n {
            velocities[i].x -= positions[i].x * config.centerStrength * alpha
            velocities[i].y -= positions[i].y * config.centerStrength * alpha
        }

        for i in 0..<n {
            if let fixed = pinned[i] {
                positions[i] = fixed
                velocities[i] = Point(x: 0, y: 0)
                continue
            }
            velocities[i].x *= 1 - config.velocityDecay
            velocities[i].y *= 1 - config.velocityDecay
            positions[i].x += velocities[i].x
            positions[i].y += velocities[i].y
        }
    }

    /// 離 point 最近、在 radius 範圍內的節點。
    public func nearest(to point: Point, within radius: Double) -> Int? {
        var best: Int?
        var bestDistance = Double.infinity
        for (index, position) in positions.enumerated() {
            let dx = position.x - point.x, dy = position.y - point.y
            let distance = (dx * dx + dy * dy).squareRoot() - radii[index]
            if distance <= radius, distance < bestDistance {
                best = index
                bestDistance = distance
            }
        }
        return best
    }

    /// 所有節點的範圍（含半徑）。沒有節點時是 nil。
    public func bounds(of indices: [Int]? = nil) -> (minX: Double, minY: Double, maxX: Double, maxY: Double)? {
        let selected = indices ?? Array(positions.indices)
        guard !selected.isEmpty else { return nil }
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        for index in selected where positions.indices.contains(index) {
            let p = positions[index], r = radii[index]
            minX = min(minX, p.x - r)
            minY = min(minY, p.y - r)
            maxX = max(maxX, p.x + r)
            maxY = max(maxY, p.y + r)
        }
        guard minX.isFinite else { return nil }
        return (minX, minY, maxX, maxY)
    }
}

/// 穩定的字串雜湊（FNV-1a）。Swift 的 hashValue 每次啟動都不同，不能拿來排版。
public enum StableHash {
    public static func value(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    /// 0..<1 的穩定小數。
    public static func unit(_ text: String) -> Double {
        Double(value(text) % 1_000_003) / 1_000_003
    }
}
