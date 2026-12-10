import Foundation

/// 雨強分級（App 自訂）。CWA 的「大雨／豪雨」是 24 小時累積雨量的定義，不能拿來分雨強；
/// 這裡用常見的國際分法（mm/h）：小雨 < 2.5、中雨 < 10、大雨 < 50、豪大雨 ≥ 50。
public enum RainIntensity: Int, Sendable, Codable, Comparable, CaseIterable {
    case none, light, moderate, heavy, violent

    /// 低於 0.5 mm/h 當成沒有雨（雷達 ≈ 20 dBZ）。
    public static let threshold = 0.5

    public init(rate: Double) {
        switch rate {
        case ..<Self.threshold: self = .none
        case ..<2.5: self = .light
        case ..<10: self = .moderate
        case ..<50: self = .heavy
        default: self = .violent
        }
    }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public enum RainState: String, Sendable, Codable {
    case dry, approaching, raining, easing, ended, unknown, stale
    /// 正在下、而且接下來雨勢明顯變大（分級往上跳）。
    case intensifying
}

public enum Confidence: Int, Sendable, Codable, Comparable {
    case low, medium, high
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct TimeWindow: Sendable, Equatable, Codable {
    public var earliest: Date
    public var latest: Date
    public init(earliest: Date, latest: Date) { self.earliest = earliest; self.latest = latest }
}

/// 一段時間的雨。`rate`（mm/h）與 `accumulation`（mm）分開，不能混用。
public struct RainSegment: Sendable, Equatable, Codable {
    public var start: Date
    public var end: Date
    public var rate: Double?
    public var accumulation: Double?

    public var intensity: RainIntensity? {
        if let rate { return RainIntensity(rate: rate) }
        if let accumulation {
            let hours = end.timeIntervalSince(start) / 3600
            return hours > 0 ? RainIntensity(rate: accumulation / hours) : nil
        }
        return nil
    }
}

public enum RainSource: String, Sendable, Codable {
    /// CWA 雷達合成回波（O-A0059-001）＋ App 的外延與 Z-R 換算
    case radarExtrapolation
    /// CWA 未來 1 小時雷達定量降雨預報（F-B0046-001），只有 1 小時累積量
    case cwaQPF1h
    /// CWA 自動雨量站 10 分鐘雨量（O-A0002-001）
    case raingauge
}

/// 短時降雨結果（規劃書 6.2 RainForecast）。
public struct RainForecast: Sendable, Equatable, Codable {
    /// 資料時間（雷達觀測時間；只有 QPF 時是 QPF 的時間）。
    public var issuedAt: Date
    public var validUntil: Date
    public var resolutionMinutes: Int
    public var segments: [RainSegment]
    public var onsetWindow: TimeWindow?
    public var endWindow: TimeWindow?
    public var state: RainState
    public var confidence: Confidence
    public var sources: [RainSource]
    /// CWA 官方的未來 1 小時累積雨量（mm），有就附上。
    public var cwaAccumulation1h: Double?
}

/// 引擎的輸入：都已經對到使用者所在格點。
public struct RainInputs: Sendable, Equatable {
    public var now: Date
    /// 雷達資料時間與每 10 分鐘的回波（index 0＝觀測，1…6＝外延）。
    public var radarTime: Date?
    public var reflectivity: [Double?]
    public var motion: MotionVector?
    /// CWA 未來 1 小時累積雨量（mm）與資料時間。
    public var qpf1h: Double?
    public var qpfTime: Date?
    /// 最近雨量站的 10 分鐘雨量（mm）與觀測時間。
    public var gauge10Min: Double?
    public var gaugeTime: Date?

    public init(now: Date, radarTime: Date? = nil, reflectivity: [Double?] = [], motion: MotionVector? = nil,
                qpf1h: Double? = nil, qpfTime: Date? = nil, gauge10Min: Double? = nil, gaugeTime: Date? = nil) {
        self.now = now
        self.radarTime = radarTime
        self.reflectivity = reflectivity
        self.motion = motion
        self.qpf1h = qpf1h
        self.qpfTime = qpfTime
        self.gauge10Min = gauge10Min
        self.gaugeTime = gaugeTime
    }
}

/// 狀態機的記憶：用來做遲滯，避免一下有雨一下沒雨地反覆觸發。
public struct RainMemory: Sendable, Equatable, Codable {
    public var state: RainState = .unknown
    public var since: Date?
    /// 連續幾次判定「現在沒下、接下來也不會下」。
    public var dryRuns: Int = 0
    /// 連續幾次沒有預估到開始時間。
    public var noOnsetRuns: Int = 0

    public init() {}
}

public struct RainEngine: Sendable {
    /// 雷達資料超過這個年紀就不拿來倒數（CWA 通常晚 7–15 分鐘上架）。
    public var maxRadarAge: TimeInterval = 30 * 60
    public var maxQPFAge: TimeInterval = 40 * 60
    public var maxGaugeAge: TimeInterval = 25 * 60
    /// 雨停要連續幾次確認才算結束（每次約 10 分鐘）。
    public var dryRunsToEnd = 2
    /// 「即將下雨」要連續幾次沒預估到才退回無雨。
    public var noOnsetRunsToClear = 2
    /// 「雨停了」顯示多久後回到無雨。
    public var endedHold: TimeInterval = 30 * 60
    /// 移動向量的有效格點數低於這個，信心降一級。
    public var minMotionSupport = 80

    public init() {}

    public func evaluate(_ input: RainInputs, memory: inout RainMemory) -> RainForecast {
        let now = input.now
        let radarFresh = input.radarTime.map { now.timeIntervalSince($0) <= maxRadarAge } ?? false
        let qpfFresh = input.qpfTime.map { now.timeIntervalSince($0) <= maxQPFAge } ?? false
        let gaugeFresh = input.gaugeTime.map { now.timeIntervalSince($0) <= maxGaugeAge } ?? false
        let gaugeWet = gaugeFresh && (input.gauge10Min ?? 0) > 0

        var sources: [RainSource] = []
        var segments: [RainSegment] = []
        var resolution = 10
        var issued = input.radarTime ?? input.qpfTime ?? now
        let usableRadar = radarFresh && input.reflectivity.count >= 2 && input.reflectivity[0] != nil

        if usableRadar, let t0 = input.radarTime {
            sources.append(.radarExtrapolation)
            let rates = input.reflectivity.map { $0.map(ReflectivityRain.rate(dBZ:)) }
            for i in 0..<(rates.count - 1) {
                let start = t0.addingTimeInterval(Double(i) * 600)
                let end = start.addingTimeInterval(600)
                guard end > now else { continue }  // 已經過去的時段不顯示
                let pair = [rates[i], rates[i + 1]].compactMap { $0 }
                let rate: Double? = pair.isEmpty ? nil : pair.reduce(0, +) / Double(pair.count)
                segments.append(RainSegment(start: max(start, now), end: end, rate: rate, accumulation: nil))
            }
        } else if qpfFresh, let q = input.qpf1h, let t0 = input.qpfTime {
            sources.append(.cwaQPF1h)
            resolution = 60
            issued = t0
            // 累積量是整個小時的：時段不裁切，否則換算雨強會被放大
            segments = [RainSegment(start: t0, end: t0.addingTimeInterval(3600), rate: nil, accumulation: q)]
        }
        if gaugeFresh { sources.append(.raingauge) }
        if qpfFresh, input.qpf1h != nil, !sources.contains(.cwaQPF1h) { sources.append(.cwaQPF1h) }

        let validUntil = segments.last?.end ?? now
        func wet(_ s: RainSegment) -> Bool { (s.intensity ?? .none) > .none }

        // 沒有任何可用資料
        guard !segments.isEmpty else {
            let state: RainState = (input.radarTime == nil && input.qpfTime == nil) ? .unknown : .stale
            transition(&memory, to: state, now: now)
            return RainForecast(issuedAt: issued, validUntil: now, resolutionMinutes: resolution, segments: [],
                                onsetWindow: nil, endWindow: nil, state: state, confidence: .low,
                                sources: sources, cwaAccumulation1h: qpfFresh ? input.qpf1h : nil)
        }

        let radarWetNow = resolution == 10 && wet(segments[0])
        let rainingNow = gaugeWet || radarWetNow
        var onset: TimeWindow?
        var ending: TimeWindow?
        if resolution == 10 {
            if !rainingNow, let i = segments.indices.first(where: { wet(segments[$0]) }) {
                onset = TimeWindow(earliest: segments[i].start, latest: segments[i].end)
            }
            if rainingNow {
                // 連續兩段（或到最後）都沒雨才算停，避免短暫間歇就宣告雨停
                for i in segments.indices where !wet(segments[i]) {
                    let next = i + 1 < segments.count ? segments[i + 1] : nil
                    if next.map({ !wet($0) }) ?? true {
                        ending = TimeWindow(earliest: segments[i].start, latest: segments[i].end)
                        break
                    }
                }
            }
        }

        // 狀態機
        let state: RainState
        let qpfWet = resolution == 60 && wet(segments[0])
        if rainingNow {
            memory.dryRuns = 0
            memory.noOnsetRuns = 0
            let falling = segments.count >= 3 && (segments[2].rate ?? 0) < (segments[0].rate ?? 0) * 0.6
            let nowLevel = segments[0].intensity ?? .none
            let peakSoon = segments.prefix(4).compactMap(\.intensity).max() ?? .none
            let rising = !falling && ending == nil && resolution == 10 && peakSoon > nowLevel && peakSoon >= .moderate
            state = (ending != nil || falling) ? .easing : (rising ? .intensifying : .raining)
        } else if onset != nil || qpfWet {
            memory.dryRuns = 0
            memory.noOnsetRuns = 0
            state = .approaching
        } else {
            memory.dryRuns += 1
            memory.noOnsetRuns += 1
            switch memory.state {
            case .raining, .easing, .intensifying:
                state = memory.dryRuns >= dryRunsToEnd ? .ended : .easing
            case .approaching:
                state = memory.noOnsetRuns >= noOnsetRunsToClear ? .dry : .approaching
            case .ended:
                let held = memory.since.map { now.timeIntervalSince($0) < endedHold } ?? false
                state = held ? .ended : .dry
            default:
                state = .dry
            }
        }
        transition(&memory, to: state, now: now)

        // 信心：資料越新、移動向量越可靠、時間越近越高；只有 1 小時累積量時一律低
        var confidence: Confidence
        if resolution == 60 {
            confidence = .low
        } else {
            let age = input.radarTime.map { now.timeIntervalSince($0) } ?? .infinity
            confidence = age <= 15 * 60 ? .high : .medium
            if (input.motion?.support ?? 0) < minMotionSupport { confidence = min(confidence, .medium) }
            let horizon = (onset?.earliest ?? ending?.earliest).map { $0.timeIntervalSince(now) } ?? 0
            // 回推驗證：10 分鐘後的命中率明顯比 40 分鐘後高（見 docs/PHASE0.md）
            if horizon > 20 * 60 { confidence = min(confidence, .medium) }
            if horizon > 35 * 60 { confidence = .low }
            if gaugeFresh, radarWetNow != gaugeWet { confidence = .low }  // 雷達和雨量站不一致
        }

        return RainForecast(issuedAt: issued, validUntil: validUntil, resolutionMinutes: resolution,
                            segments: segments, onsetWindow: onset, endWindow: ending, state: state,
                            confidence: confidence, sources: sources,
                            cwaAccumulation1h: qpfFresh ? input.qpf1h : nil)
    }

    private func transition(_ m: inout RainMemory, to s: RainState, now: Date) {
        if m.state != s { m.since = now }
        m.state = s
    }
}

extension RainState {
    /// 這個狀態要不要有即時動態。ended 會留著顯示「雨停了」一段時間，由引擎決定何時回到 dry。
    public var wantsLiveActivity: Bool {
        switch self {
        case .approaching, .raining, .easing, .intensifying, .ended: true
        case .dry, .unknown, .stale: false
        }
    }
}
