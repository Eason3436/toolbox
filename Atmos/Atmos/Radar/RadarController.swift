import AtmosCore
import CoreGraphics
import Foundation
import Observation

/// 雷達地圖的狀態：影格（過去兩小時觀測＋現在＋App 外延的未來一小時）、選取、播放。
@MainActor
@Observable
final class RadarController {
    enum FrameKind: Equatable { case history, latest, forecast }

    struct Frame: Identifiable, Equatable {
        var time: Date
        var kind: FrameKind
        var image: CGImage?
        var bounds: GeoBounds?
        var grid: SparseGrid?
        var failed = false
        var id: Date { time }

        static func == (a: Frame, b: Frame) -> Bool {
            a.time == b.time && a.kind == b.kind && (a.image == nil) == (b.image == nil) && a.failed == b.failed
        }
    }

    private(set) var frames: [Frame] = []
    var selected = 0
    private(set) var isPlaying = false
    private(set) var loading = false
    private(set) var error: String?
    private(set) var motion: MotionVector?
    var layer: RadarProvider.Layer = .reflectivity {
        didSet { if layer != oldValue { Task { await loadLayer() } } }
    }
    /// 單張雨量圖層
    private(set) var rainfallImage: (CGImage, GeoBounds)?
    private(set) var rainfallTime: Date?
    var opacity: Double = UserDefaults.standard.object(forKey: "radar.opacity") as? Double ?? 0.8 {
        didSet { UserDefaults.standard.set(opacity, forKey: "radar.opacity") }
    }
    /// 播放速度（每秒幾張）
    var speed: Double = UserDefaults.standard.object(forKey: "radar.speed") as? Double ?? 0.5 {
        didSet { UserDefaults.standard.set(speed, forKey: "radar.speed") }
    }
    var historyHours: Double = 2

    private var playTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?

    var current: Frame? { frames.indices.contains(selected) ? frames[selected] : nil }
    var latestIndex: Int? { frames.firstIndex { $0.kind == .latest } }

    /// 打開雷達地圖時呼叫：先拿最新一張，馬上顯示；再往回抓歷史、最後算外延。
    func load() {
        loadTask?.cancel()
        loadTask = Task { await reload() }
    }

    private func reload() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            let latest = try await RadarProvider.shared.latestTime()
            let times = RadarTimeline.history(latest: latest, hours: historyHours)
            // 沿用已經有的影格
            let old = Dictionary(uniqueKeysWithValues: frames.filter { $0.kind != .forecast }.map { ($0.time, $0) })
            var list: [Frame] = times.map { t in
                var f = old[t] ?? Frame(time: t, kind: .history)
                f.kind = t == latest ? .latest : .history
                return f
            }
            list += RadarTimeline.future(from: latest).map { Frame(time: $0, kind: .forecast) }
            let wasAtLatest = current?.kind == .latest || frames.isEmpty
            frames = list
            if wasAtLatest, let li = latestIndex { selected = li }

            // 最新一張先
            if let li = latestIndex, frames[li].image == nil { await fetch(index: li, isLatest: true) }
            // 歷史：新到舊，三張一起
            let pending = frames.indices.filter { frames[$0].kind == .history && frames[$0].image == nil }.reversed()
            var it = Array(pending)
            while !it.isEmpty, !Task.isCancelled {
                let batch = Array(it.prefix(3))
                it.removeFirst(min(3, it.count))
                await withTaskGroup(of: (Int, SparseGrid?).self) { group in
                    for i in batch {
                        let t = frames[i].time
                        group.addTask { (i, try? await RadarProvider.shared.reflectivity(at: t, isLatest: false)) }
                    }
                    for await (i, g) in group { apply(g, at: i) }
                }
            }
            buildForecast()
            await RadarProvider.shared.pruneDisk()
        } catch {
            self.error = Net.describe(error)
        }
    }

    private func fetch(index i: Int, isLatest: Bool) async {
        let t = frames[i].time
        let g = try? await RadarProvider.shared.reflectivity(at: t, isLatest: isLatest)
        apply(g, at: i)
    }

    private func apply(_ g: SparseGrid?, at i: Int) {
        guard frames.indices.contains(i) else { return }
        guard let g, let r = RadarImage.reflectivity(g) else {
            frames[i].failed = true
            return
        }
        frames[i].grid = g
        frames[i].image = r.0
        frames[i].bounds = r.1
    }

    /// 用最新一張與 30 分鐘前那張估計整體移動，平移出未來 6 張（App 估計，畫面標示）。
    private func buildForecast() {
        guard let li = latestIndex, let now = frames[li].grid else { return }
        let past = frames.first { abs($0.time.timeIntervalSince(frames[li].time) + 1800) < 60 }?.grid
        let v = past.flatMap { Nowcaster.motion(previous: $0, current: now, minutesApart: 30) }
        motion = v
        guard let v else { return }
        for (k, i) in frames.indices.filter({ frames[$0].kind == .forecast }).enumerated() {
            let g = Nowcaster.advect(now, motion: v, steps: k + 1)
            if let r = RadarImage.reflectivity(g) {
                frames[i].grid = g
                frames[i].image = r.0
                frames[i].bounds = r.1
            }
        }
    }

    private func loadLayer() async {
        stop()
        guard layer != .reflectivity else { return }
        rainfallImage = nil
        do {
            let g = try await RadarProvider.shared.rainfall(layer)
            rainfallImage = RadarImage.rainfall(g)
            rainfallTime = g.dateTime
        } catch {
            self.error = Net.describe(error)
        }
    }

    // MARK: - 播放

    func togglePlay() { isPlaying ? stop() : play() }

    func play() {
        guard frames.count > 1, layer == .reflectivity else { return }
        isPlaying = true
        playTask?.cancel()
        playTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let interval = 1.0 / max(0.25, self.speed * 4)
                let atEnd = self.selected >= self.frames.count - 1
                try? await Task.sleep(for: .seconds(atEnd ? interval * 3 : interval))
                guard !Task.isCancelled else { return }
                // 跳過還沒載好的
                var next = (self.selected + 1) % self.frames.count
                var tries = 0
                while self.frames[next].image == nil, tries < self.frames.count {
                    next = (next + 1) % self.frames.count
                    tries += 1
                }
                self.selected = next
            }
        }
    }

    func stop() {
        playTask?.cancel()
        playTask = nil
        isPlaying = false
    }

    func label(for f: Frame) -> String {
        switch f.kind {
        case .history: return Fmt.time(f.time)
        case .latest: return "\(Fmt.time(f.time)) 最新"
        case .forecast:
            let m = Int((f.time.timeIntervalSince(frames[latestIndex ?? 0].time) / 60).rounded())
            return "+\(m) 分鐘"
        }
    }
}
