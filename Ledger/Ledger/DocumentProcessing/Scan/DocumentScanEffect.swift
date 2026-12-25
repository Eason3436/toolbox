import SwiftUI

/// 文件數據化掃描：給縮圖和時間軸就能放在任何畫面。
/// 排版大小等於文件大小，光暈畫在外面不佔位置。
struct DocumentScanEffect: View {
    let assets: DocumentScanAssets
    let motion: ScanMotion
    let clock: ScanClock
    /// 收尾動畫播完時呼叫一次
    var onSettled: () -> Void = {}

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        // 不指定間隔：跟著螢幕更新，支援 ProMotion 的機種就是 120Hz
        TimelineView(.animation(paused: !clock.isRunning)) { timeline in
            let time = clock.elapsed(at: timeline.date)
            let frame = motion.frame(at: time)
            Canvas { context, _ in
                DocumentScanRenderer(assets: assets, scale: displayScale).draw(frame, time: time, in: &context)
            }
            .onChange(of: frame.isSettled, initial: true) { _, settled in
                if settled { onSettled() }
            }
        }
        .frame(width: assets.layout.canvasSize.width, height: assets.layout.canvasSize.height)
        .frame(width: assets.layout.documentSize.width, height: assets.layout.documentSize.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
