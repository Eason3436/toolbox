import Foundation

/// Wake 刻度的物理模型：移植自 Bencho「Wake slider」（MIT，Copyright (c) 2026 Lorenzo Cabra，
/// https://bencho.dev/licence；授權全文見 Atmos/ThirdPartyNotices.md）。
///
/// 原理：
/// - 每個刻度有自己的「能量」（0…1）。
/// - 手指經過刻度時，依拖曳速度注入能量：慢慢拖幾乎沒有能量（刻度只是被選取填色），
///   快速拖過的刻度會彈起來。`push = (1 − e^(−v/900)) × (強度/60)`：速度越快越接近 1，但不會無限大。
/// - 每一格畫面都把能量乘上 `e^(−dt × 6.5)`，較早經過的刻度先回落，形成跟著手指的尾波。
/// - 刻度高度 = 靜止高度 × (1 + 能量 × 1.6)。
/// - 速度做 50/50 平滑，避免單一觸控事件的雜訊讓刻度忽高忽低。
/// - dt 上限 0.05 秒：App 卡住一下（或從背景回來）時不會一次衰減光。
/// 所有能量都低於 0.002 就停下來，不再要求畫面更新。
public struct WakePhysics: Sendable, Equatable {
    public private(set) var energy: [Double]
    /// Wake 強度（原始預設 60）。
    public var intensity: Double
    public var decayRate: Double = 6.5
    public var stopThreshold: Double = 0.002
    public var scaleGain: Double = 1.6
    /// 速度的「半飽和」尺度（pt/s）。原始程式是 CSS px/s；iPhone 的 pt 跟 CSS px 尺寸相近，沿用。
    public var speedScale: Double = 900

    private var lastPosition: Double?
    private var lastTime: Double?
    public private(set) var smoothedSpeed: Double = 0

    public init(count: Int, intensity: Double = 60) {
        energy = Array(repeating: 0, count: max(1, count))
        self.intensity = intensity
    }

    public var count: Int { energy.count }

    /// 所有刻度都靜止了（可以停掉畫面更新）。
    public var isSettled: Bool { energy.allSatisfy { $0 < stopThreshold } }

    /// 第 i 個刻度的高度倍率。
    public func scale(_ i: Int) -> Double {
        guard energy.indices.contains(i) else { return 1 }
        return 1 + energy[i] * scaleGain
    }

    /// 手指移到 `position`（以刻度為單位，0 = 第一個刻度中心），時間 `time`（秒）。
    /// 從上一個位置到這個位置之間經過的刻度都注入能量（快速拖曳不會跳過刻度）。
    public mutating func drag(to position: Double, time: Double) {
        defer { lastPosition = position; lastTime = time }
        guard let p0 = lastPosition, let t0 = lastTime else { return }
        let dt = max(time - t0, 1.0 / 240)
        let pitchSpeed = abs(position - p0) / dt              // 刻度／秒
        smoothedSpeed = smoothedSpeed * 0.5 + pitchSpeed * 0.5
        inject(from: p0, to: position, speed: smoothedSpeed * pointsPerTick)
    }

    /// 刻度間距（pt），把「刻度／秒」換回 pt/s 再套原本的常數。
    public var pointsPerTick: Double = 7

    mutating func inject(from a: Double, to b: Double, speed: Double) {
        let push = (1 - exp(-speed / speedScale)) * (intensity / 60)
        guard push > 0 else { return }
        let lo = max(0, Int(min(a, b).rounded())), hi = min(count - 1, Int(max(a, b).rounded()))
        guard lo <= hi else { return }
        for i in lo...hi {
            energy[i] = min(1, max(energy[i], push))
        }
    }

    /// 放開手指：能量照常衰減，不再注入。
    public mutating func endDrag() {
        lastPosition = nil
        lastTime = nil
        smoothedSpeed = 0
    }

    /// 前進一格畫面。回傳是否還在動。
    @discardableResult
    public mutating func step(dt rawDT: Double) -> Bool {
        let dt = min(0.05, max(0, rawDT))
        let decay = exp(-dt * decayRate)
        var moving = false
        for i in energy.indices {
            let e = energy[i] * decay
            energy[i] = e < stopThreshold ? 0 : e
            if energy[i] > 0 { moving = true }
        }
        return moving
    }

    /// 減少動態效果：不要尾波。
    public mutating func reset() {
        for i in energy.indices { energy[i] = 0 }
        endDrag()
    }
}
