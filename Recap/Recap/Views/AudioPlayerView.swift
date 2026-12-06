import AVFoundation
import Observation
import SwiftUI

@MainActor
@Observable
final class AudioPlayerModel: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private(set) var isPlaying = false
    private(set) var duration: TimeInterval = 0
    var currentTime: TimeInterval = 0
    private var timer: Timer?

    func load(_ url: URL) {
        stop()
        player = try? AVAudioPlayer(contentsOf: url)
        player?.delegate = self
        player?.prepareToPlay()
        duration = player?.duration ?? 0
        currentTime = 0
    }

    var isLoaded: Bool { player != nil }

    func toggle() {
        guard let player else { return }
        Haptics.toggle()
        if player.isPlaying {
            player.pause()
            isPlaying = false
            timer?.invalidate()
        } else {
            let session = AVAudioSession.sharedInstance()
            if session.category != .playAndRecord {
                try? session.setCategory(.playback, mode: .spokenAudio)
                try? session.setActive(true)
            }
            player.play()
            isPlaying = true
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.currentTime = self?.player?.currentTime ?? 0 }
            }
        }
    }

    func seek(_ time: TimeInterval) {
        player?.currentTime = time
        currentTime = time
    }

    func skip(_ delta: TimeInterval) {
        Haptics.soft()
        seek(max(0, min(duration, currentTime + delta)))
    }

    func stop() {
        player?.stop()
        isPlaying = false
        timer?.invalidate()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        MainActor.assumeIsolated {
            isPlaying = false
            timer?.invalidate()
            currentTime = 0
        }
    }
}

struct AudioPlayerView: View {
    let url: URL
    var title: String? = nil
    @State private var model = AudioPlayerModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.caption).foregroundStyle(.secondary) }
            if model.isLoaded {
                HStack(spacing: 14) {
                    Button { model.skip(-15) } label: { Image(systemName: "gobackward.15") }
                        .accessibilityLabel("倒退 15 秒")
                    Button { model.toggle() } label: {
                        Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.largeTitle)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityLabel(model.isPlaying ? "暫停" : "播放")
                    Button { model.skip(15) } label: { Image(systemName: "goforward.15") }
                        .accessibilityLabel("快轉 15 秒")
                    VStack(spacing: 2) {
                        Slider(value: Binding(get: { model.currentTime }, set: { model.seek($0) }), in: 0...max(1, model.duration))
                        HStack {
                            Text(Duration.seconds(model.currentTime).formatted(.time(pattern: .minuteSecond)))
                            Spacer()
                            Text(Duration.seconds(model.duration).formatted(.time(pattern: .minuteSecond)))
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            } else {
                Label("找不到音檔", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { model.load(url) }
        .onDisappear { model.stop() }
    }
}

/// 一堂課的所有音檔串成一條：時間是整堂課的累計時間，播完一個自動接下一個。
@MainActor
@Observable
final class LecturePlayerModel: NSObject, AVAudioPlayerDelegate {
    struct Item: Equatable, Sendable {
        let url: URL
        /// 在整堂課的起點（秒）
        let base: TimeInterval
        let duration: TimeInterval
        let title: String
    }

    private(set) var items: [Item] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    /// 整堂課的累計時間
    private(set) var currentTime: TimeInterval = 0
    private(set) var missing = false
    private var player: AVAudioPlayer?
    private var timer: Timer?

    var total: TimeInterval { items.last.map { $0.base + $0.duration } ?? 0 }
    var current: Item? { items.indices.contains(index) ? items[index] : nil }

    func load(_ items: [Item]) {
        guard items != self.items else { return }
        stop()
        self.items = items
        currentTime = 0
        prepare(0)
    }

    @discardableResult
    private func prepare(_ i: Int) -> Bool {
        guard items.indices.contains(i) else { return false }
        player?.stop()
        index = i
        player = try? AVAudioPlayer(contentsOf: items[i].url)
        player?.delegate = self
        player?.prepareToPlay()
        missing = player == nil
        return player != nil
    }

    /// 累計時間對應到哪個檔案的第幾秒（落在空檔就給下一個檔案的開頭）
    nonisolated static func locate(_ offset: TimeInterval, in items: [Item]) -> (index: Int, local: TimeInterval)? {
        guard !items.isEmpty else { return nil }
        for (i, item) in items.enumerated() {
            if offset < item.base { return (i, 0) }
            if offset < item.base + item.duration { return (i, offset - item.base) }
        }
        return (items.count - 1, items[items.count - 1].duration)
    }

    func toggle() {
        Haptics.toggle()
        isPlaying ? pause() : play()
    }

    func play() {
        if player == nil, !prepare(index) { return }
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord {
            try? session.setCategory(.playback, mode: .spokenAudio)
            try? session.setActive(true)
        }
        player?.play()
        isPlaying = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        timer?.invalidate()
    }

    private func tick() {
        guard let player, let item = current else { return }
        currentTime = item.base + player.currentTime
    }

    func seek(_ offset: TimeInterval) {
        guard let target = Self.locate(offset, in: items) else { return }
        let wasPlaying = isPlaying
        if target.index != index || player == nil {
            prepare(target.index)
            if wasPlaying { player?.play() }
        }
        player?.currentTime = target.local
        currentTime = items[target.index].base + target.local
    }

    /// 點逐字稿的時間：跳到那裡開始播
    func play(at offset: TimeInterval) {
        seek(offset)
        if !isPlaying { play() }
    }

    func skip(_ delta: TimeInterval) {
        Haptics.soft()
        seek(max(0, min(total, currentTime + delta)))
    }

    func stop() {
        player?.stop()
        isPlaying = false
        timer?.invalidate()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        MainActor.assumeIsolated {
            guard player === self.player else { return }
            if index + 1 < items.count, prepare(index + 1) {
                currentTime = items[index].base
                self.player?.play()
            } else {
                isPlaying = false
                timer?.invalidate()
                prepare(0)
                currentTime = 0
            }
        }
    }
}

struct LecturePlayerView: View {
    let model: LecturePlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.items.count > 1, let item = model.current {
                Text("第 \(model.index + 1)／\(model.items.count) 個檔案・\(item.title)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if model.missing {
                Label("找不到音檔", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                Button { model.skip(-15) } label: { Image(systemName: "gobackward.15") }
                    .accessibilityLabel("倒退 15 秒")
                Button { model.toggle() } label: {
                    Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.largeTitle)
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(model.isPlaying ? "暫停" : "播放")
                Button { model.skip(15) } label: { Image(systemName: "goforward.15") }
                    .accessibilityLabel("快轉 15 秒")
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { model.currentTime }, set: { model.seek($0) }), in: 0...max(1, model.total))
                    HStack {
                        Text(model.currentTime.clockText)
                        Spacer()
                        Text(model.total.clockText)
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .disabled(model.items.isEmpty)
        }
    }
}
