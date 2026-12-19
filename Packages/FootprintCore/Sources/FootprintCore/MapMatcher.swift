import Foundation

/// 隱藏式馬可夫模型地圖匹配（Newson & Krumm 2009 的做法，針對稀疏、整分鐘的時間軸資料調整）。
/// 觀測機率：點到道路的距離（高斯）；轉移機率：路網距離和直線距離差多少、預估車程跟實際時間合不合。
public struct MapMatcher {
    public struct Parameters: Sendable {
        /// 候選道路搜尋半徑（公尺）。
        public var radius: Double
        /// 定位誤差標準差（公尺）。
        public var sigma: Double
        /// 最多幾個候選。
        public var candidateLimit = 16
        /// 轉移機率的尺度：β = betaBase + betaFactor × 直線距離。越小越不允許繞路。
        public var betaBase = 10.0
        public var betaFactor = 0.05
        /// 跳過一個點（當成離群點）的代價（對數機率）。
        public var skipPenalty = 12.0

        public static func defaults(for profile: RoadProfile) -> Parameters {
            switch profile {
            case .car: return Parameters(radius: 60, sigma: 15)
            case .bike: return Parameters(radius: 45, sigma: 12)
            case .foot: return Parameters(radius: 40, sigma: 10)
            case .rail: return defaults(for: .train)
            }
        }

        /// 軌道的定位點常常很不準（地下、高架、時間軸只記車站位置），半徑放大；
        /// 但只會找對應的軌道類型，不會因此吸到道路上。
        public static func defaults(for mode: TravelMode) -> Parameters {
            var p: Parameters
            switch mode {
            case .train, .highSpeedRail: p = Parameters(radius: 250, sigma: 60)
            case .subway: p = Parameters(radius: 350, sigma: 100)
            case .monorail: p = Parameters(radius: 150, sigma: 40)
            case .tram: p = Parameters(radius: 80, sigma: 20)
            default: return defaults(for: mode.profile ?? .car)
            }
            p.betaBase = 50
            p.betaFactor = 0.1
            return p
        }
    }

    public struct Observation: Sendable {
        public var coordinate: Coordinate
        public var time: Date
    }

    public struct Match: Sendable {
        /// 每個觀測點選到的候選（nil = 附近沒有路，或跟前後接不起來）。
        public var choices: [Candidate?]
        /// 連續選到的點之間的路徑：key 是前一個點的索引，value 是（下一個點的索引, 路徑）。
        public var paths: [Int: (next: Int, path: RoutePath)]
        /// 每個觀測點附近有沒有可以吸附的路。
        public var hasCandidates: [Bool]
    }

    let router: Router
    let parameters: Parameters
    /// 每個位置能吸附哪些道路類型（例如航廈、車站範圍裡的步行點只能吸附人行步道）。
    let allowedAt: ((Coordinate) -> RoadClass.Mask)?

    public init(router: Router, parameters: Parameters, allowedAt: ((Coordinate) -> RoadClass.Mask)? = nil) {
        self.router = router
        self.parameters = parameters
        self.allowedAt = allowedAt
    }

    public func match(_ observations: [Observation]) -> Match {
        let n = observations.count
        var choices = [Candidate?](repeating: nil, count: n)
        var paths: [Int: (next: Int, path: RoutePath)] = [:]
        let net = router.network
        let candidates = observations.map { o -> [Candidate] in
            var mask = router.allowed
            if let allowedAt { mask.bits &= allowedAt(o.coordinate).bits }
            return net.candidates(near: o.coordinate, radius: parameters.radius, limit: parameters.candidateLimit, allowed: mask)
        }

        // 一條鏈：連續可以接起來的觀測點。back[k][c] = (前一步在鏈裡的位置, 前一步的候選)。
        var chainIndices: [Int] = []
        var scores: [[Double]] = []
        var back: [[(Int, Int)]] = []

        func finishChain() {
            guard let lastScores = scores.last, !lastScores.isEmpty else { return }
            var c = lastScores.indices.max { lastScores[$0] < lastScores[$1] }!
            var k = chainIndices.count - 1
            var picked: [(obs: Int, cand: Int)] = []
            while k >= 0 {
                picked.append((chainIndices[k], c))
                let (pk, pc) = back[k][c]
                if pk < 0 { break }
                k = pk; c = pc
            }
            picked.reverse()
            for (obs, cand) in picked { choices[obs] = candidates[obs][cand] }
            for (x, y) in zip(picked, picked.dropFirst()) {
                let a = candidates[x.obs][x.cand], b = candidates[y.obs][y.cand]
                let (maxS, maxM) = limits(observations[x.obs], observations[y.obs])
                if let p = router.path(from: a.position, to: b.position, maxSeconds: maxS, maxMeters: maxM) {
                    paths[x.obs] = (y.obs, p)
                }
            }
            chainIndices = []; scores = []; back = []
        }

        func start(_ j: Int, _ emission: [Double]) {
            chainIndices = [j]; scores = [emission]; back = [[(Int, Int)](repeating: (-1, -1), count: emission.count)]
        }

        for j in 0..<n {
            let cs = candidates[j]
            guard !cs.isEmpty else { continue } // 附近沒有路：跳過，之後再放回路線上
            let emission = cs.map { -0.5 * ($0.distance / parameters.sigma) * ($0.distance / parameters.sigma) }
            guard !chainIndices.isEmpty else { start(j, emission); continue }
            var next = [Double](repeating: -.infinity, count: cs.count)
            var from = [(Int, Int)](repeating: (-1, -1), count: cs.count)
            // 從前一步接過來；也可以跳過前一步（把它當離群點），但要付出代價。
            let lastK = chainIndices.count - 1
            for (k, penalty) in [(lastK, 0.0), (lastK - 1, parameters.skipPenalty)] where k >= 0 {
                let prev = chainIndices[k]
                let a = observations[prev], b = observations[j]
                let straight = Geo.distance(a.coordinate, b.coordinate)
                let dt = max(1, b.time.timeIntervalSince(a.time))
                let (maxS, maxM) = limits(a, b)
                let previousScores = scores[k]
                for (pi, pc) in candidates[prev].enumerated() where previousScores[pi] > -.infinity {
                    let reaches = router.reach(from: pc.position, to: cs.map(\.position), maxSeconds: maxS, maxMeters: maxM)
                    for (ci, r) in reaches.enumerated() {
                        guard let r else { continue }
                        let s = previousScores[pi] - penalty + transition(route: r, straight: straight, dt: dt) + emission[ci]
                        if s > next[ci] { next[ci] = s; from[ci] = (k, pi) }
                    }
                }
            }
            if next.allSatisfy({ $0 == -.infinity }) {
                // 接不起來：結束這條鏈，從這個點重新開始。
                finishChain()
                start(j, emission)
            } else {
                chainIndices.append(j); scores.append(next); back.append(from)
            }
        }
        finishChain()
        return Match(choices: choices, paths: paths, hasCandidates: candidates.map { !$0.isEmpty })
    }

    /// 轉移的對數機率。
    func transition(route: Router.Reach, straight: Double, dt: Double) -> Double {
        let beta = parameters.betaBase + parameters.betaFactor * straight
        var logp = -abs(route.meters - straight) / beta
        // 時間軸的時間只到整分鐘，多給 60 秒。
        let available = dt + 60
        if route.seconds > available * 1.3 + 60 { logp -= (route.seconds - available * 1.3 - 60) / 30 }
        return logp
    }

    func limits(_ a: Observation, _ b: Observation) -> (Double, Double) {
        let dt = max(1, b.time.timeIntervalSince(a.time))
        let straight = Geo.distance(a.coordinate, b.coordinate)
        return (max(240, 2.5 * (dt + 60) + 120), 4 * straight + 1500)
    }
}
