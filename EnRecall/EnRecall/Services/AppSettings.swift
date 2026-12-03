import SwiftUI

/// @AppStorage 的 key 集中在這裡
enum SettingsKey {
    static let appearance = "appearance"
    /// 配色主題（AppPalette）
    static let palette = "palette"
    static let dailyNewLimit = "dailyNewLimit"
    static let reminderEnabled = "reminderEnabled"
    /// 一天中的秒數（預設 21:00）
    static let reminderSeconds = "reminderSeconds"
    /// 複習時接下來出什麼：混合／只背新字／只複習
    static let reviewMix = "reviewMix"
    /// 情境回想：複習卡正面先出例句挖空（預設關）
    static let clozeFront = "clozeFront"
    /// 把學習紀錄傳給 Claude 連接器（預設開）
    static let shareStats = "shareStats"
    /// 測驗上次選的題型、範圍、題數
    static let quizKind = "quizKind"
    static let quizScope = "quizScope"
    static let quizCount = "quizCount"
    /// 單字 PDF 上次選的用途、範圍、牌組（一行一個 id）、字數、份量、方向、紙張
    static let handoutKind = "handoutKind"
    static let handoutRange = "handoutRange"
    static let handoutDeck = "handoutDeck"
    static let handoutCount = "handoutCount"
    static let handoutAmount = "handoutAmount"
    static let handoutDirection = "handoutDirection"
    /// A4／對折小書
    static let handoutPaper = "handoutPaper"
    /// 發音聲音（AVSpeechSynthesisVoice.identifier，空字串＝自動）
    static let speechVoice = "speechVoice"
    /// 語速（預設語速的倍數）
    static let speechRate = "speechRate"
}

/// 複習時接下來出什麼
enum ReviewMix: String, CaseIterable, Identifiable {
    case mixed
    case newOnly
    case reviewOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mixed: "混合"
        case .newOnly: "新字"
        case .reviewOnly: "複習"
        }
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "跟隨系統"
        case .light: "淺色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum AppDefaults {
    static let dailyNewLimit = 20
    static let reminderSeconds = 21 * 3600
}
