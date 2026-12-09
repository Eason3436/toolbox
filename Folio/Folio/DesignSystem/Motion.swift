import SwiftUI

/// 動畫：短、可中斷、有目的。一律用 spring；開了「減少動態效果」就改成淡入淡出。
enum Motion {
    static let expand = Animation.spring(duration: 0.38, bounce: 0.12)
    static let snappy = Animation.spring(duration: 0.28, bounce: 0.1)
    static let fade = Animation.easeInOut(duration: 0.2)

    static func expand(reduceMotion: Bool) -> Animation { reduceMotion ? fade : expand }
}

extension View {
    /// 觸覺回饋可以在設定關掉
    func appFeedback<T: Equatable>(_ feedback: SensoryFeedback, trigger: T) -> some View {
        modifier(AppFeedback(feedback: feedback, trigger: trigger))
    }
}

private struct AppFeedback<T: Equatable>: ViewModifier {
    let feedback: SensoryFeedback
    let trigger: T
    @AppStorage(SettingsKeys.haptics) private var haptics = true

    func body(content: Content) -> some View {
        content.sensoryFeedback(feedback, trigger: trigger) { _, _ in haptics }
    }
}
