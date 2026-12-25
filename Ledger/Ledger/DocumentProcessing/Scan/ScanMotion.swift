import Foundation

/// 掃描動畫的時間軸：給經過的秒數，算出這一刻的 `scanProgress`。
///
/// 掃描線、遮罩、字元矩陣全部只讀 `Frame.progress`，所以不會各跑各的。
/// 只用 Foundation，方便單元測試。
struct ScanMotion: Equatable, Sendable {
    /// 結束時停在哪一邊
    enum Ending: Equatable, Sendable {
        /// 恢復成原始文件（單筆：接著飛到表單）
        case document
        /// 停在字元矩陣（批次：接著排成交易列）
        case matrix

        var target: Double { self == .document ? 0 : 1 }
    }

    struct Frame: Equatable, Sendable {
        /// 0：整份是原始文件；1：整份是字元矩陣；中間值就是掃描線的位置
        var progress: Double
        /// 掃描線的速度，除以最大速度後在 -1…1；正數往下。光暈拖在相反方向
        var drift: Double
        var beamOpacity: Double
        /// 收尾動畫播完了
        var isSettled: Bool
    }

    private struct Settle: Equatable {
        var start: Double
        var from: Double
        var velocity: Double
        var target: Double
        var duration: Double
    }

    /// 單程時間；來回就是兩倍
    static let passDuration = 1.7
    private static let peakVelocity = Double.pi / 2 / passDuration

    private var settle: Settle?

    var isFinishing: Bool { settle != nil }

    /// 處理結束：從目前的位置和速度接到終點，不會突然跳一下。
    /// 第一趟還沒掃完時先把那一趟掃完；`immediately`（失敗、取消）就不等
    mutating func finish(at elapsed: Double, ending: Ending, immediately: Bool = false) {
        guard settle == nil else { return }
        let start = immediately ? max(elapsed, 0) : max(elapsed, Self.passDuration)
        let (from, velocity) = Self.loop(at: start)
        let distance = abs(ending.target - from)
        let movingAway = (ending.target - from) * velocity < 0
        let duration = 0.35 + 0.7 * distance + (movingAway ? 0.2 : 0)
        settle = Settle(start: start, from: from, velocity: velocity, target: ending.target, duration: duration)
    }

    func frame(at elapsed: Double) -> Frame {
        let t = max(elapsed, 0)
        let fadeIn = Self.smoothstep(t / 0.25)
        guard let settle, t >= settle.start else {
            let (progress, velocity) = Self.loop(at: t)
            return Frame(progress: progress, drift: velocity / Self.peakVelocity, beamOpacity: fadeIn, isSettled: false)
        }
        let u = min((t - settle.start) / settle.duration, 1)
        // Hermite 曲線：起點接上原本的速度，終點速度是 0
        let u2 = u * u, u3 = u2 * u
        let h00 = 2 * u3 - 3 * u2 + 1
        let h10 = u3 - 2 * u2 + u
        let h01 = 3 * u2 - 2 * u3
        let raw = h00 * settle.from + h10 * settle.duration * settle.velocity + h01 * settle.target
        let slope = (6 * u2 - 6 * u) * (settle.from - settle.target) / settle.duration
            + (3 * u2 - 4 * u + 1) * settle.velocity
        let fadeOut = 1 - Self.smoothstep((u - 0.35) / 0.65)
        return Frame(progress: min(max(raw, 0), 1),
                     drift: min(max(slope / Self.peakVelocity, -1), 1),
                     beamOpacity: min(fadeIn, fadeOut),
                     isSettled: u >= 1)
    }

    /// 一直來回：每一趟都是 ease-in-out（餘弦），轉彎處速度是 0
    private static func loop(at elapsed: Double) -> (progress: Double, velocity: Double) {
        let pass = elapsed / passDuration
        let index = floor(pass)
        let u = pass - index
        let eased = (1 - cos(.pi * u)) / 2
        let speed = Double.pi / 2 * sin(.pi * u) / passDuration
        let goingDown = index.truncatingRemainder(dividingBy: 2) == 0
        return goingDown ? (eased, speed) : (1 - eased, -speed)
    }

    static func smoothstep(_ x: Double) -> Double {
        let u = min(max(x, 0), 1)
        return u * u * (3 - 2 * u)
    }
}

/// 只在畫面看得到時往前走的碼錶：進背景暫停、回前景從同一個位置繼續
struct ScanClock: Equatable, Sendable {
    private var accumulated: TimeInterval = 0
    private var runningSince: Date?

    var isRunning: Bool { runningSince != nil }

    func elapsed(at now: Date) -> TimeInterval {
        accumulated + (runningSince.map { max(now.timeIntervalSince($0), 0) } ?? 0)
    }

    mutating func start(at now: Date) {
        accumulated = 0
        runningSince = now
    }

    mutating func pause(at now: Date) {
        accumulated = elapsed(at: now)
        runningSince = nil
    }

    mutating func resume(at now: Date) {
        guard runningSince == nil else { return }
        runningSince = now
    }
}
