import AtmosCore
import SwiftUI

/// Wake 刻度的動畫狀態（每個刻度的能量）。是 class：每一格畫面都要改，但不希望整頁跟著重畫，
/// 只有包著它的 TimelineView／Canvas 會重畫。物理本身在 AtmosCore 的 `WakePhysics`（有單元測試）。
@MainActor
final class WakeEngine {
    private(set) var physics: WakePhysics
    private var lastFrame: Date?

    init(count: Int, intensity: Double) {
        physics = WakePhysics(count: count, intensity: intensity)
    }

    func resize(count: Int, intensity: Double) {
        guard physics.count != count || physics.intensity != intensity else { return }
        physics = WakePhysics(count: count, intensity: intensity)
    }

    func setPitch(_ pt: Double) { physics.pointsPerTick = pt }

    func drag(to position: Double, time: Date) {
        physics.drag(to: position, time: time.timeIntervalSinceReferenceDate)
    }

    func endDrag() { physics.endDrag() }

    /// 前進到 `date`；回傳是不是已經靜止。
    func advance(to date: Date) -> Bool {
        let dt = lastFrame.map { date.timeIntervalSince($0) } ?? 0
        lastFrame = date
        physics.step(dt: dt)
        return physics.isSettled
    }

    func scale(_ i: Int) -> Double { physics.scale(i) }

    func reset() {
        physics.reset()
        lastFrame = nil
    }
}

/// 時間軸刻度選取器（Bencho Wake slider 的原生移植，見 ThirdPartyNotices.md）。
///
/// - 慢慢拖：刻度只是被選到、填色。
/// - 快速拖：經過的刻度依速度彈起，形成跟著手指的尾波，放開後自然回落。
/// - 跨過一個刻度（一個有效時間）時給輕微的選取震動。
/// - Wake 只是互動回饋：刻度高度不代表任何氣象數值（資料畫在上面的圖表裡）。
struct WakeTimeline: View {
    let count: Int
    @Binding var selection: Int
    /// 每個刻度的顏色（例如歷史、現在、預報）。
    var tint: (Int) -> Color = { _ in .white }
    /// 刻度下方的時間標籤。
    var labels: [Int: String] = [:]
    /// 無障礙：讀出第 i 個刻度代表什麼。
    var describe: (Int) -> String = { "\($0 + 1)" }
    var accessibilityLabel: String = "時間"
    var restHeight: CGFloat = 20
    var maxTickWidth: CGFloat = 3
    var intensity: Double = 60
    var isEnabled = true
    /// 幾個刻度算同一個有效時間（例如 36 個刻度對 6 段 10 分鐘）：只有跨過組別才震動、無障礙一次跳一組。
    var group: (Int) -> Int = { $0 }
    var onScrubbing: (Bool) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var engine: WakeEngine?
    @State private var animating = false
    @State private var dragging = false

    private var height: CGFloat { restHeight * 2.6 }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let pitch = geo.size.width / CGFloat(max(count, 1))
                TimelineView(.animation(minimumInterval: nil, paused: !animating)) { tl in
                    Canvas(rendersAsynchronously: false) { ctx, size in
                        draw(ctx, size: size, pitch: pitch, date: tl.date)
                    }
                }
                .contentShape(Rectangle())
                .highPriorityGesture(dragGesture(pitch: pitch), including: isEnabled ? .all : .none)
                .onAppear { engine?.setPitch(Double(pitch)) }
                .onChange(of: pitch) { _, p in engine?.setPitch(Double(p)) }
            }
            .frame(height: height)

            if !labels.isEmpty {
                GeometryReader { geo in
                    let pitch = geo.size.width / CGFloat(max(count, 1))
                    ForEach(labels.sorted(by: { $0.key < $1.key }), id: \.key) { i, text in
                        Text(text)
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(AtmosColor.tertiaryText)
                            .fixedSize()
                            .position(x: min(max(pitch * (CGFloat(i) + 0.5), 14), geo.size.width - 14), y: 7)
                    }
                }
                .frame(height: 14)
                .accessibilityHidden(true)
            }
        }
        .opacity(isEnabled ? 1 : 0.4)
        .onAppear {
            if engine == nil { engine = WakeEngine(count: count, intensity: intensity) }
            Haptics.prepare()
        }
        .onChange(of: count) { _, c in engine?.resize(count: c, intensity: intensity) }
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(describe(selection))
        .accessibilityAdjustableAction { dir in
            let g = group(selection)
            switch dir {
            case .increment:
                if let next = (selection..<count).first(where: { group($0) != g }) { select(next) }
            case .decrement:
                if let prev = (0..<selection).last(where: { group($0) != g }) {
                    // 跳到上一組的第一個刻度
                    let pg = group(prev)
                    select((0...prev).first { group($0) == pg } ?? prev)
                }
            @unknown default: break
            }
        }
    }

    private func draw(_ ctx: GraphicsContext, size: CGSize, pitch: CGFloat, date: Date) {
        let settled = engine?.advance(to: date) ?? true
        if settled && !dragging && animating {
            Task { @MainActor in animating = false }
        }
        let w = min(maxTickWidth, max(1.5, pitch * 0.45))
        for i in 0..<count {
            let s = CGFloat(engine?.scale(i) ?? 1)
            let h = min(size.height, restHeight * s)
            let x = pitch * (CGFloat(i) + 0.5) - w / 2
            // 從中線往上下長（跟原版一樣），容器高度是靜止高度的 2.6 倍，彈起不會超出
            let rect = CGRect(x: x, y: (size.height - h) / 2, width: w, height: h)
            let selected = i == selection
            let filled = i <= selection
            var color = tint(i)
            if !filled { color = color.opacity(0.32) }
            let path = Path(roundedRect: rect, cornerRadius: w / 2)
            ctx.fill(path, with: .color(color))
            if selected {
                // 選取的刻度：加高一點、加一個亮點（形狀不只靠顏色）
                let cap = CGRect(x: pitch * (CGFloat(i) + 0.5) - 2.5, y: max(0, rect.minY - 8), width: 5, height: 5)
                ctx.fill(Path(ellipseIn: cap), with: .color(.white))
            }
        }
    }

    private func dragGesture(pitch: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                if !dragging {
                    dragging = true
                    onScrubbing(true)
                }
                let position = Double(v.location.x / pitch - 0.5)
                let idx = min(count - 1, max(0, Int(position.rounded())))
                select(idx)
                guard !reduceMotion, let engine else { return }
                engine.drag(to: min(Double(count - 1), max(0, position)), time: v.time)
                if !animating { animating = true }
            }
            .onEnded { _ in
                dragging = false
                engine?.endDrag()
                onScrubbing(false)
            }
    }

    private func select(_ i: Int) {
        guard i != selection else { return }
        let crossed = group(i) != group(selection)
        selection = i
        if crossed { Haptics.selection() }
    }
}

/// 數值滑桿版的 Wake（雷達透明度、播放速度）。
struct WakeSlider: View {
    var title: String
    @Binding var value: Double          // 0…1
    var ticks = 28
    var format: (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }

    @State private var index = 0

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(AtmosFont.secondary)
                .foregroundStyle(AtmosColor.secondaryText)
                .frame(width: 64, alignment: .leading)
            WakeTimeline(count: ticks, selection: $index, describe: { format(Double($0) / Double(ticks - 1)) },
                         accessibilityLabel: title, restHeight: 16, maxTickWidth: 2.5)
            Text(format(value))
                .font(AtmosFont.secondary.monospacedDigit())
                .foregroundStyle(AtmosColor.primaryText)
                .frame(width: 48, alignment: .trailing)
                .contentTransition(.numericText())
        }
        .onAppear { index = Int((value * Double(ticks - 1)).rounded()) }
        .onChange(of: index) { _, i in value = Double(i) / Double(ticks - 1) }
    }
}
