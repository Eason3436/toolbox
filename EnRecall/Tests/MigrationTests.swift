import Testing
import Foundation
import SwiftData
@testable import EnRecall

/// 0.26.1 的資料表（加考前清單欄位之前），只留存檔用的欄位和關係。
/// 用來做一份「舊版 App 存的 .store」，再用新版的 schema 打開，確認自動升級不會掉資料
enum LegacySchema0261: VersionedSchema {
    static let versionIdentifier = Schema.Version(0, 26, 1)
    static var models: [any PersistentModel.Type] { [Deck.self, Card.self, ReviewLog.self, CardContent.self, DeckLink.self] }

    @Model
    final class Deck {
        @Attribute(.unique) var id: String
        var name: String
        var kindRaw: String = "custom"
        var categoryRaw: String = "word"
        var modeRaw: String = "active"
        var resumeModeRaw: String = "active"
        var orderRaw: String = "sequential"
        var dailyNewLimit: Int = 10
        var newCardsAll: Bool = false
        var sortIndex: Int = 0
        var packVersion: Int?
        var level: Int?
        var createdAt: Date = Date()
        var lastImportedAt: Date?
        var contentFormat: Int = 0

        @Relationship(deleteRule: .cascade, inverse: \Card.deck)
        var cards: [Card] = []

        @Relationship(deleteRule: .cascade, inverse: \DeckLink.deck)
        var links: [DeckLink] = []

        init(id: String, name: String, kindRaw: String, sortIndex: Int) {
            self.id = id
            self.name = name
            self.kindRaw = kindRaw
            self.sortIndex = sortIndex
        }
    }

    @Model
    final class Card {
        @Attribute(.unique) var id: String
        var word: String
        var wordNorm: String
        var pos: String?
        var zh: String
        var example: String?
        var exampleZh: String?
        var phonetic: String?
        var sourceRaw: String = "library"
        var isRetired: Bool = false
        var sortIndex: Int = 0
        var addedAt: Date = Date()
        var deck: Deck?
        @Relationship(deleteRule: .cascade, inverse: \DeckLink.card)
        var links: [DeckLink] = []
        var stateRaw: Int = 0
        var stability: Double = 0
        var difficulty: Double = 0
        var due: Date = Date()
        var lastReview: Date?
        var reps: Int = 0
        var lapses: Int = 0

        init(id: String, word: String, zh: String, sortIndex: Int) {
            self.id = id
            self.word = word
            self.wordNorm = word.lowercased()
            self.zh = zh
            self.sortIndex = sortIndex
        }
    }

    @Model
    final class ReviewLog {
        var cardId: String
        var deckId: String?
        var rating: Int
        var stateBeforeRaw: Int = 0
        var reviewedAt: Date
        var elapsedDays: Double = 0
        var scheduledDays: Double = 0

        init(cardId: String, deckId: String?, rating: Int, reviewedAt: Date) {
            self.cardId = cardId
            self.deckId = deckId
            self.rating = rating
            self.reviewedAt = reviewedAt
        }
    }

    @Model
    final class CardContent {
        @Attribute(.unique) var id: String
        var data: Data

        init(id: String, data: Data) {
            self.id = id
            self.data = data
        }
    }

    @Model
    final class DeckLink {
        @Attribute(.unique) var key: String
        var deck: Deck?
        var card: Card?
        var sortIndex: Int = 0
        var addedAt: Date = Date()

        init(key: String, sortIndex: Int) {
            self.key = key
            self.sortIndex = sortIndex
        }
    }
}

@MainActor
struct StoreUpgradeTests {
    /// 用 0.26.1 的資料表存一份 .store（放在暫存資料夾，檔名跟 App 一樣）
    private func writeLegacyStore(at url: URL, due: Date, reviewedAt: Date) throws {
        let schema = Schema(versionedSchema: LegacySchema0261.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        let level = LegacySchema0261.Deck(id: "gsat-4", name: "學測 Level 4", kindRaw: "storePack", sortIndex: 0)
        let magazine = LegacySchema0261.Deck(id: "custom:old", name: "雜誌 11/30", kindRaw: "custom", sortIndex: 1)
        magazine.newCardsAll = true
        context.insert(level)
        context.insert(magazine)

        let ability = LegacySchema0261.Card(id: "w:ability", word: "ability", zh: "能力", sortIndex: 0)
        ability.stateRaw = FSRSState.review.rawValue
        ability.stability = 12.5
        ability.difficulty = 4.2
        ability.reps = 3
        ability.due = due
        context.insert(ability)
        ability.deck = level
        // Claude 寫的字：ID 是 UUID，不是從拼字算出來的
        let claude = LegacySchema0261.Card(id: "claude:6F1D3C0A-0000-4000-8000-000000000001", word: "erosion", zh: "侵蝕", sortIndex: 0)
        context.insert(claude)
        claude.deck = magazine

        let link = LegacySchema0261.DeckLink(key: "custom:old|w:ability", sortIndex: 1)
        context.insert(link)
        link.deck = magazine
        link.card = ability

        context.insert(LegacySchema0261.ReviewLog(cardId: "w:ability", deckId: "gsat-4", rating: 3, reviewedAt: reviewedAt))
        context.insert(LegacySchema0261.CardContent(id: "w:ability", data: Data("{}".utf8)))
        try context.save()
    }

    @Test func oldStoreOpensWithNewFieldsAndKeepsEverything() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "upgrade-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "EnRecall.store")
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        let reviewedAt = Date(timeIntervalSince1970: 1_799_000_000)

        try writeLegacyStore(at: url, due: due, reviewedAt: reviewedAt)

        // 新版：同一個檔案、App 的 schema（不能刪掉重建）
        let config = ModelConfiguration(schema: AppDatabase.schema, url: url)
        let container = try ModelContainer(for: AppDatabase.schema, configurations: config)
        let context = ModelContext(container)

        let decks = try context.fetch(FetchDescriptor<Deck>(sortBy: [SortDescriptor(\.sortIndex)]))
        #expect(decks.map(\.id) == ["gsat-4", "custom:old"])
        // 舊牌組沒有用途：一律是自主單字書，不會被當成考前清單
        #expect(decks.allSatisfy { $0.studyPurposeRaw == nil && $0.studyPurpose == .wordbook && !$0.isExam })
        #expect(decks.allSatisfy { $0.examDate == nil && $0.examSource == nil })
        #expect(decks[1].newCardsAll)

        let cards = try context.fetch(FetchDescriptor<Card>())
        #expect(Set(cards.map(\.id)) == ["w:ability", "claude:6F1D3C0A-0000-4000-8000-000000000001"])
        let ability = try #require(cards.first { $0.id == "w:ability" })
        #expect(ability.state == .review)
        #expect(ability.stability == 12.5)
        #expect(ability.difficulty == 4.2)
        #expect(ability.reps == 3)
        #expect(ability.due == due)
        #expect(ability.deck?.id == "gsat-4")

        let links = try context.fetch(FetchDescriptor<DeckLink>())
        #expect(links.map(\.key) == ["custom:old|w:ability"])
        #expect(links.first?.card?.id == "w:ability")
        #expect(links.first?.scheduledDate == nil)
        #expect(links.first?.assignmentCompletedAt == nil)

        let logs = try context.fetch(FetchDescriptor<ReviewLog>())
        #expect(logs.count == 1)
        #expect(logs.first?.reviewedAt == reviewedAt)
        #expect(try context.fetchCount(FetchDescriptor<CardContent>()) == 1)

        // 升級後可以寫新欄位、存檔、重開
        let magazine = try #require(decks.first { $0.id == "custom:old" })
        magazine.studyPurpose = .exam
        magazine.examSource = .schoolMagazine
        magazine.examDate = due
        links.first?.scheduledDate = reviewedAt
        try context.save()

        let reopened = ModelContext(try ModelContainer(for: AppDatabase.schema, configurations: config))
        let again = try reopened.fetch(FetchDescriptor<Deck>()).first { $0.id == "custom:old" }
        #expect(again?.isExam == true)
        #expect(again?.examSource == .schoolMagazine)
        #expect(again?.examDate == due)
        #expect(try reopened.fetch(FetchDescriptor<DeckLink>()).first?.scheduledDate == reviewedAt)
        #expect(try reopened.fetchCount(FetchDescriptor<Card>()) == 2)
    }
}
