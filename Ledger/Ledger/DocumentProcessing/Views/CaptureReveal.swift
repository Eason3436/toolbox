import SwiftUI

/// 辨識完回到表單時，欄位依序淡入、往上滑一小段
struct CaptureReveal: ViewModifier {
    let isHidden: Bool
    let order: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(isHidden ? 0 : 1)
            .offset(y: isHidden && !reduceMotion ? 14 : 0)
            // 面板蓋上來時直接藏起來；只有回來時才依序出現
            .animation(isHidden ? nil : Motion.layout.delay(0.08 + Double(order) * 0.07), value: isHidden)
    }
}
