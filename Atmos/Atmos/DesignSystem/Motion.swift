import SwiftUI
import UIKit

/// Atmos Motion System：動畫都要有目的（回饋、引導、維持空間脈絡）、時間短、可以中斷。
/// 一律用 spring，不用固定延遲串動畫。減少動態效果時，用淡入淡出或直接換。
enum Motion {
    /// 卡片展開、頁面內容換位
    static let layout = Animation.spring(response: 0.42, dampingFraction: 0.86)
    /// 按壓回饋
    static let press = Animation.spring(response: 0.25, dampingFraction: 0.7)
    /// 圖表模式切換（同一組欄位換內容）
    static let chartMorph = Animation.spring(response: 0.38, dampingFraction: 0.9)
    /// 天空場景換天氣（慢、不搶戲）
    static let scene = Animation.easeInOut(duration: 1.2)
    /// 數字更新
    static let numeric = Animation.spring(response: 0.35, dampingFraction: 0.9)

    static func layout(reduceMotion: Bool) -> Animation { reduceMotion ? .easeInOut(duration: 0.15) : layout }
}

/// 觸覺回饋：只在選取跨過一個有效時間點、或確認動作時給，快速拖曳時限制頻率。設定可關。
@MainActor
enum Haptics {
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static var lastSelection: CFTimeInterval = 0

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: "haptics.enabled") as? Bool ?? true
    }

    /// 選取改變（每 45 ms 最多一次，避免快速拖曳時變成持續震動）。
    static func selection() {
        guard enabled else { return }
        let now = CACurrentMediaTime()
        guard now - lastSelection > 0.045 else { return }
        lastSelection = now
        selectionGenerator.selectionChanged()
        selectionGenerator.prepare()
    }

    static func prepare() {
        guard enabled else { return }
        selectionGenerator.prepare()
    }

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}
