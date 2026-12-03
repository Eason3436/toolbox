import Foundation

/// 牌組從哪裡來
enum DeckKind: String, Codable {
    /// 單字商店下載的包（id = 包 id，例如 gsat-1）
    case storePack
    /// 從 Claude 匯入建立的牌組（id = "custom:" + UUID）
    case custom
}

/// 記憶卡／片語卡／句型卡（牌組頁上方的分段）
enum DeckCategory: String, Codable, CaseIterable, Identifiable {
    case word
    case phrase
    /// 從 Claude 送來的句型（雜誌、課文整理出來的）
    case pattern

    var id: String { rawValue }

    var title: String {
        switch self {
        case .word: "記憶卡"
        case .phrase: "片語卡"
        case .pattern: "句型卡"
        }
    }

    /// 首頁「練習模式」的名稱
    var practiceTitle: String {
        switch self {
        case .word: "記憶卡"
        case .phrase: "片語記憶卡"
        case .pattern: "句型記憶卡"
        }
    }

    var tileLabel: String {
        switch self {
        case .word: "Aa"
        case .phrase: "Ph"
        case .pattern: "St"
        }
    }

    /// 「120 字」「80 條」「12 個句型」
    func countText(_ count: Int) -> String {
        switch self {
        case .word: "\(count.formatted()) 字"
        case .phrase: "\(count.formatted()) 條"
        case .pattern: "\(count.formatted()) 個句型"
        }
    }
}

/// 牌組的出卡模式
enum DeckMode: String, Codable, CaseIterable, Identifiable {
    case paused
    case active
    case reviewOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .paused: "暫停"
        case .active: "出新卡"
        case .reviewOnly: "只出複習"
        }
    }

    /// 牌組卡上的分段選擇（暫停是旁邊另一顆鍵）
    static let running: [DeckMode] = [.active, .reviewOnly]
}

/// 牌組的用途（0.27.0）：有考試日期的考前清單，或沒有期限的自主單字書
enum StudyPurpose: String, Codable, CaseIterable, Identifiable {
    case exam
    case wordbook

    var id: String { rawValue }

    var title: String {
        switch self {
        case .exam: "考前清單"
        case .wordbook: "自主單字書"
        }
    }
}

/// 考前清單的單字從哪裡來
enum ExamSource: String, Codable, CaseIterable, Identifiable {
    case tutor
    case schoolMagazine
    case `class`
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tutor: "家教"
        case .schoolMagazine: "學校雜誌"
        case .class: "課堂"
        case .other: "其他"
        }
    }

    var systemImage: String {
        switch self {
        case .tutor: "person.2"
        case .schoolMagazine: "magazine"
        case .class: "graduationcap"
        case .other: "tag"
        }
    }
}

/// 新卡出現順序
enum NewCardOrder: String, Codable, CaseIterable, Identifiable {
    case sequential
    case random

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sequential: "依序"
        case .random: "隨機抽"
        }
    }
}

enum CardSource: String, Codable {
    /// 單字庫（商店的單字包或片語總表）
    case library
    /// Claude 寫的（例句旁顯示「AI 例句」）
    case claude
}

/// FSRS 卡片狀態
enum FSRSState: Int, Codable {
    case new = 0
    case learning = 1
    case review = 2
    case relearning = 3
}

/// 評分：1 不會 / 2 模糊 / 3 認識 / 4 很熟
enum Rating: Int, Codable, CaseIterable, Identifiable {
    case again = 1
    case hard = 2
    case good = 3
    case easy = 4

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .again: "不會"
        case .hard: "模糊"
        case .good: "認識"
        case .easy: "很熟"
        }
    }
}
