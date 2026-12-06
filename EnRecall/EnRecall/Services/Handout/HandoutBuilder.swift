import Foundation
import SwiftData

/// PDF 的用途
enum HandoutKind: String, CaseIterable, Identifiable {
    /// 講義：一字一列，字義、例句、延伸
    case notes
    /// 自測卷：一題一列＋作答線，答案在右邊折起來的那欄
    case test
    /// 速查表：照記得的程度分組，三欄，一行一字
    case sheet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notes: "講義"
        case .test: "自測卷"
        case .sheet: "速查表"
        }
    }

    var subtitle: String {
        switch self {
        case .notes: "讀：雙欄字卡，字義、例句、搭配"
        case .test: "考：答案在右邊，沿虛線往後折就蓋住"
        case .sheet: "查：照熟不熟分組，考前快速掃過"
        }
    }
}

/// 要印哪些字
enum HandoutRange: String, CaseIterable, Identifiable {
    /// 背過的字裡記得的機率最低的
    case weakest
    /// 今天複習過的
    case today
    /// 最近 7 天複習過的
    case recent
    /// 選的牌組（照牌組的順序，含還沒背的）
    case deck

    var id: String { rawValue }

    var title: String {
        switch self {
        case .weakest: "最常忘"
        case .today: "今天背的"
        case .recent: "最近 7 天"
        case .deck: "牌組"
        }
    }
}

/// 份量（講義才有差別）
enum HandoutAmount: String, CaseIterable, Identifiable {
    case brief
    case standard
    case full

    var id: String { rawValue }

    var title: String {
        switch self {
        case .brief: "精簡"
        case .standard: "標準"
        case .full: "完整"
        }
    }
}

/// 自測卷的方向
enum HandoutDirection: String, CaseIterable, Identifiable {
    case zhToEn
    case enToZh

    var id: String { rawValue }

    var title: String {
        switch self {
        case .zhToEn: "中→英"
        case .enToZh: "英→中"
        }
    }
}

/// 紙張版面
enum HandoutPaper: String, CaseIterable, Identifiable {
    /// 一般 A4 直印
    case a4
    /// 對折小書：每頁排成 A5，兩頁並排印在 A4 橫的正反面，整疊對折就是一本小書（頁序自動排好）
    case booklet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .a4: "A4"
        case .booklet: "對折小書（A5）"
        }
    }
}

struct HandoutOptions: Equatable {
    var kind: HandoutKind = .notes
    var range: HandoutRange = .weakest
    /// 範圍是牌組時：選了哪些（照牌組的排序印）
    var deckIDs: [String] = []
    var count = 30
    var amount: HandoutAmount = .standard
    var direction: HandoutDirection = .zhToEn
    /// 印過的字也印（預設跳過）
    var includePrinted = false
    var paper: HandoutPaper = .a4

    static let countRange = 5...300
}

/// PDF 上的一個字
struct HandoutEntry {
    let card: Card
    let detail: CardDetail?
    /// 現在記得的機率（0–1）；還沒背過是 nil
    let recall: Double?

    var isPattern: Bool { detail?.pattern != nil || card.deck?.category == .pattern }
    var isPhrase: Bool { !isPattern && (detail?.phrase != nil || card.deck?.category == .phrase) }

    /// ●●●○○；還沒背過是「新字」
    var memoryText: String {
        guard let recall else { return "新字" }
        let filled = min(5, max(0, Int((recall * 5).rounded())))
        return String(repeating: "●", count: filled) + String(repeating: "○", count: 5 - filled)
    }

    /// 學測級別（L1–L6）
    var levelText: String? { card.deck?.level.map { "L\($0)" } }
}

/// 這個範圍有幾個字、幾個印過
struct HandoutTally: Equatable {
    /// 範圍裡全部（含印過的）
    var matched = 0
    /// 其中印過的
    var printed = 0
    /// 這次會印幾個
    var willPrint = 0
}

enum HandoutBuilder {
    /// 範圍的說明（頁首、頁尾、檔名）
    @MainActor
    static func rangeTitle(_ options: HandoutOptions, context: ModelContext) -> String {
        guard options.range == .deck else { return options.range.title }
        let names = decks(options.deckIDs, context: context).map(\.name)
        switch names.count {
        case 0: return options.range.title
        case 1, 2: return names.joined(separator: "、")
        default: return "\(names[0]) 等 \(names.count) 個牌組"
        }
    }

    /// 要印的字：範圍裡、照順序，跳過印過的（除非 includePrinted），取前 count 個
    @MainActor
    static func entries(_ options: HandoutOptions, context: ModelContext, now: Date = Date(),
                        printed: Set<String> = []) throws -> [HandoutEntry] {
        let recall = recaller(now: now)
        var cards = try candidates(options, context: context, now: now)
        if !options.includePrinted {
            cards = cards.filter { !printed.contains($0.id) }
        }
        return cards.prefix(max(options.count, 1)).map { card in
            HandoutEntry(card: card, detail: CardDetail.load(for: card.id, in: context), recall: recall(card))
        }
    }

    /// 設定頁即時顯示：範圍裡幾個字、幾個印過、這次印幾個
    @MainActor
    static func tally(_ options: HandoutOptions, context: ModelContext, now: Date = Date(),
                      printed: Set<String>) throws -> HandoutTally {
        let cards = try candidates(options, context: context, now: now)
        let printedCount = cards.reduce(0) { $0 + (printed.contains($1.id) ? 1 : 0) }
        let available = options.includePrinted ? cards.count : cards.count - printedCount
        return HandoutTally(matched: cards.count, printed: printedCount, willPrint: min(available, max(options.count, 1)))
    }

    /// 範圍裡的卡，照要印的順序（還沒跳過印過的、還沒取前幾個）
    @MainActor
    static func candidates(_ options: HandoutOptions, context: ModelContext, now: Date = Date()) throws -> [Card] {
        let recall = recaller(now: now)
        var cards: [Card]
        switch options.range {
        case .deck:
            var seen: Set<String> = []
            cards = decks(options.deckIDs, context: context)
                .flatMap(\.orderedActiveCards)
                .filter { seen.insert($0.id).inserted }
        case .weakest:
            cards = try allCards(context).filter { !$0.isNew }
        case .today, .recent:
            let days = options.range == .today ? 0 : 6
            let start = Calendar.current.date(byAdding: .day, value: -days, to: Calendar.current.startOfDay(for: now)) ?? now
            let logs = try context.fetch(FetchDescriptor<ReviewLog>(predicate: #Predicate { $0.reviewedAt >= start }))
            let ids = Set(logs.map(\.cardId))
            cards = try allCards(context).filter { ids.contains($0.id) }
        }
        if options.range != .deck {
            // 記得的機率低的先印
            cards.sort { (recall($0) ?? 0) < (recall($1) ?? 0) }
        }
        // 自測卷不出句型（沒有單一答案）
        if options.kind == .test {
            cards = cards.filter { $0.deck?.category != .pattern }
        }
        return cards
    }

    private static func recaller(now: Date) -> (Card) -> Double? {
        let scheduler = FSRSScheduler()
        return { card in
            guard !card.isNew else { return nil }
            let elapsed = card.lastReview.map { now.timeIntervalSince($0) / 86_400 } ?? 0
            return scheduler.retrievability(elapsedDays: max(elapsed, 0), stability: card.stability)
        }
    }

    @MainActor
    private static func allCards(_ context: ModelContext) throws -> [Card] {
        var seen: Set<String> = []
        return try context.fetch(FetchDescriptor<Card>())
            .filter { !$0.isRetired && seen.insert($0.id).inserted }
    }

    /// 選的牌組，照牌組自己的排序
    @MainActor
    private static func decks(_ ids: [String], context: ModelContext) -> [Deck] {
        guard !ids.isEmpty else { return [] }
        let wanted = Set(ids)
        let all = (try? context.fetch(FetchDescriptor<Deck>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        return all.filter { wanted.contains($0.id) }
    }
}
