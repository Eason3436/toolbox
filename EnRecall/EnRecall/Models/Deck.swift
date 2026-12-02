import Foundation
import SwiftData

@Model
final class Deck {
    /// 單字包：包 id（gsat-1、phrasebook）；自訂牌組："custom:" + UUID
    @Attribute(.unique) var id: String
    var name: String
    var kindRaw: String = DeckKind.custom.rawValue
    var categoryRaw: String = DeckCategory.word.rawValue
    var modeRaw: String = DeckMode.active.rawValue
    /// 暫停前是「出新卡」還是「只出複習」：按繼續就回到那個
    var resumeModeRaw: String = DeckMode.active.rawValue
    var orderRaw: String = NewCardOrder.sequential.rawValue
    /// 這個牌組每天最多出幾張新卡
    var dailyNewLimit: Int = 10
    /// 新卡一次出完：不看每天新卡，也不佔全部的每日上限（雜誌、課本單字這種一次背完的牌組）
    var newCardsAll: Bool = false
    /// 牌組頁的排序，也是領新卡的順序（小的先）
    var sortIndex: Int = 0
    /// 單字包版本（catalog.json 的 version）
    var packVersion: Int?
    /// 學測級別（1–6），片語和自訂牌組是 nil
    var level: Int?
    var createdAt: Date = Date()
    /// 最近一次從 Claude 匯入進來的時間（首頁「從 Claude 匯入」顯示最新的那個牌組）
    var lastImportedAt: Date?
    /// 安裝時的內容格式（PackInstaller.contentFormat）。比較舊就在背景重新安裝一次，進度不動
    var contentFormat: Int = 0

    // 0.27.0：考前清單／自主單字書。舊資料都是 nil，讀的時候當成自主單字書
    /// exam／wordbook（StudyPurpose）
    var studyPurposeRaw: String?
    /// 考前清單的來源：tutor／schoolMagazine／class／other（ExamSource）
    var examSourceRaw: String?
    /// 來源選「其他」時自己寫的名稱
    var examSourceLabel: String?
    /// 考試日（那天的開始）；自主單字書是 nil
    var examDate: Date?

    @Relationship(deleteRule: .cascade, inverse: \Card.deck)
    var cards: [Card] = []

    /// 從別的牌組連過來的卡（DeckLink.swift）
    @Relationship(deleteRule: .cascade, inverse: \DeckLink.deck)
    var links: [DeckLink] = []

    init(
        id: String,
        name: String,
        kind: DeckKind,
        category: DeckCategory = .word,
        mode: DeckMode = .active,
        order: NewCardOrder = .sequential,
        dailyNewLimit: Int = 10,
        sortIndex: Int = 0,
        packVersion: Int? = nil,
        level: Int? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.kindRaw = kind.rawValue
        self.categoryRaw = category.rawValue
        self.modeRaw = mode.rawValue
        self.orderRaw = order.rawValue
        self.dailyNewLimit = dailyNewLimit
        self.sortIndex = sortIndex
        self.packVersion = packVersion
        self.level = level
        self.createdAt = createdAt
    }

    var kind: DeckKind {
        get { DeckKind(rawValue: kindRaw) ?? .custom }
        set { kindRaw = newValue.rawValue }
    }

    var category: DeckCategory {
        get { DeckCategory(rawValue: categoryRaw) ?? .word }
        set { categoryRaw = newValue.rawValue }
    }

    var mode: DeckMode {
        get { DeckMode(rawValue: modeRaw) ?? .active }
        set { modeRaw = newValue.rawValue }
    }

    /// 牌組卡旁邊的暫停鍵
    var isPaused: Bool {
        get { mode == .paused }
        set {
            guard newValue != isPaused else { return }
            if newValue {
                resumeModeRaw = modeRaw
                mode = .paused
            } else {
                let resume = DeckMode(rawValue: resumeModeRaw) ?? .active
                mode = resume == .paused ? .active : resume
            }
        }
    }

    /// 出新卡／只出複習（暫停時是按繼續之後會回到的那個）
    var runMode: DeckMode {
        get {
            guard isPaused else { return mode }
            let resume = DeckMode(rawValue: resumeModeRaw) ?? .active
            return resume == .paused ? .active : resume
        }
        set {
            guard newValue != .paused else { isPaused = true; return }
            if isPaused { resumeModeRaw = newValue.rawValue } else { mode = newValue }
        }
    }

    var order: NewCardOrder {
        get { NewCardOrder(rawValue: orderRaw) ?? .sequential }
        set { orderRaw = newValue.rawValue }
    }

    /// 考前清單或自主單字書；舊牌組（nil）一律是自主單字書，不會被當成考前清單
    var studyPurpose: StudyPurpose {
        get { studyPurposeRaw.flatMap(StudyPurpose.init(rawValue:)) ?? .wordbook }
        set { studyPurposeRaw = newValue.rawValue }
    }

    var isExam: Bool { studyPurpose == .exam }

    var examSource: ExamSource? {
        get { examSourceRaw.flatMap(ExamSource.init(rawValue:)) }
        set { examSourceRaw = newValue?.rawValue }
    }

    /// 清單上顯示的來源（「其他」有自己寫的名稱就用那個）
    var examSourceTitle: String? {
        guard isExam, let source = examSource else { return nil }
        if source == .other, let label = examSourceLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        return source.title
    }

    /// 一般複習（首頁今日複習、牌組頁）用的模式：考前清單的新字照考前進度排，不在這裡出新卡，到期的複習照常
    var plannerMode: DeckMode {
        isExam && mode == .active ? .reviewOnly : mode
    }

    /// 停用（單字庫已刪除）的卡不算；連過來的卡也算
    var activeCards: [Card] { allCards.filter { !$0.isRetired } }

    /// 牌組頁、商店的小方塊文字：L1–L6、Ph、或自訂牌組的第一個字
    var tileLabel: String {
        if let level { return "L\(level)" }
        if category == .phrase { return "Ph" }
        if category == .pattern { return "St" }
        return String(name.prefix(1))
    }
}
