import Testing
import Foundation
import SwiftData
@testable import EnRecall

struct NormalizerTests {
    @Test func trimsLowercasesAndCollapsesSpaces() {
        #expect(Normalizer.normalize("  Take   Care OF ") == "take care of")
        #expect(Normalizer.normalize("one\u{2019}s") == "one's")
        #expect(Normalizer.normalize("\u{2018}cause") == "'cause")
    }

    @Test func ids() {
        #expect(Normalizer.wordID(" Ability ") == "w:ability")
        #expect(Normalizer.phraseID("Such  as") == "p:such as")
    }
}

@MainActor
struct StudyPlannerTests {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Deck.self, Card.self, ReviewLog.self, CardContent.self, DeckLink.self, configurations: config)
        return ModelContext(container)
    }

    private func addCards(_ count: Int, to deck: Deck, in context: ModelContext, prefix: String) {
        for i in 0..<count {
            let card = Card(id: "\(prefix)\(i)", word: "\(prefix)\(i)", zh: "字", sortIndex: i)
            card.deck = deck
            context.insert(card)
        }
    }

    @Test func respectsGlobalAndDeckLimits() throws {
        let context = try makeContext()
        let a = Deck(id: "a", name: "A", kind: .storePack, dailyNewLimit: 3, sortIndex: 0)
        let b = Deck(id: "b", name: "B", kind: .storePack, dailyNewLimit: 10, sortIndex: 1)
        context.insert(a)
        context.insert(b)
        addCards(5, to: a, in: context, prefix: "a")
        addCards(5, to: b, in: context, prefix: "b")

        let plan = StudyPlanner.plan(decks: [a, b], logs: [], globalNewLimit: 6)
        #expect(plan.new.count == 6)
        #expect(plan.new.filter { $0.deck?.id == "a" }.count == 3)
        // 依序：A 的前三張
        #expect(plan.new.prefix(3).map(\.id) == ["a0", "a1", "a2"])
    }

    @Test func cardInTwoDecksIsPlannedOnce() throws {
        let context = try makeContext()
        let now = Date()
        let level = Deck(id: "gsat-3", name: "學測 Level 3", kind: .storePack, sortIndex: 0)
        let magazine = Deck(id: "custom:m", name: "Enjoy English 11/16", kind: .custom, sortIndex: 1)
        context.insert(level)
        context.insert(magazine)
        addCards(2, to: level, in: context, prefix: "w")
        let crispy = try #require(level.cards.first { $0.id == "w0" })
        crispy.state = .review
        crispy.due = now.addingTimeInterval(-60)
        DeckMembership.add(crispy, to: magazine, in: context)
        try context.save()

        #expect(magazine.activeCards.map(\.id) == ["w0"])
        let plan = StudyPlanner.plan(decks: [level, magazine], logs: [], globalNewLimit: 10, now: now)
        #expect(plan.due.map(\.id) == ["w0"])
        #expect(plan.deckOf["w0"] == "gsat-3")

        // 只複習雜誌牌組：一樣是同一張卡
        let only = StudyPlanner.plan(decks: [magazine], logs: [], globalNewLimit: 10, now: now)
        #expect(only.due.first === crispy)
        #expect(only.deckOf["w0"] == "custom:m")

        // 移出雜誌牌組：卡片和進度還在學測牌組
        #expect(DeckMembership.remove(crispy, from: magazine, in: context))
        try context.save()
        #expect(magazine.activeCards.isEmpty)
        #expect(crispy.deck?.id == "gsat-3")
        #expect(crispy.state == .review)
        // 原本的牌組不能移出
        #expect(!DeckMembership.remove(crispy, from: level, in: context))
    }

    /// 考前清單的新字照考前進度在清單裡背，一般複習不出；到期的複習照常
    @Test func examDeckGivesDueReviewsButNoNewCards() throws {
        let context = try makeContext()
        let now = Date()
        let exam = Deck(id: "custom:exam", name: "小考", kind: .custom, sortIndex: 0)
        exam.studyPurpose = .exam
        exam.examDate = now.addingTimeInterval(86_400 * 5)
        context.insert(exam)
        addCards(3, to: exam, in: context, prefix: "e")
        let reviewed = try #require(exam.cards.first { $0.id == "e0" })
        reviewed.state = .review
        reviewed.due = now.addingTimeInterval(-60)

        #expect(exam.plannerMode == .reviewOnly)
        let plan = StudyPlanner.plan(decks: [exam], logs: [], globalNewLimit: 10, now: now)
        #expect(plan.due.map(\.id) == ["e0"])
        #expect(plan.new.isEmpty)

        // 舊牌組（用途 nil）照原本出新卡
        let old = Deck(id: "custom:old", name: "雜誌", kind: .custom, sortIndex: 1)
        context.insert(old)
        addCards(2, to: old, in: context, prefix: "o")
        #expect(old.studyPurpose == .wordbook)
        #expect(StudyPlanner.plan(decks: [old], logs: [], globalNewLimit: 10, now: now).new.count == 2)
    }

    @Test func pausedAndReviewOnlyDecks() throws {
        let context = try makeContext()
        let now = Date()
        let paused = Deck(id: "p", name: "P", kind: .storePack, mode: .paused, sortIndex: 0)
        let reviewOnly = Deck(id: "r", name: "R", kind: .storePack, mode: .reviewOnly, sortIndex: 1)
        context.insert(paused)
        context.insert(reviewOnly)
        addCards(3, to: paused, in: context, prefix: "p")
        addCards(3, to: reviewOnly, in: context, prefix: "r")
        for card in paused.cards + reviewOnly.cards {
            card.state = .review
            card.due = now.addingTimeInterval(-60)
        }
        if let fresh = reviewOnly.cards.first { fresh.state = .new }

        let plan = StudyPlanner.plan(decks: [paused, reviewOnly], logs: [], globalNewLimit: 20, now: now)
        #expect(plan.new.isEmpty)
        #expect(plan.due.count == 2)
        #expect(plan.due.allSatisfy { $0.deck?.id == "r" })
    }

    @Test func newCardsLearnedTodayCountAgainstLimit() throws {
        let context = try makeContext()
        let now = Date()
        let deck = Deck(id: "d", name: "D", kind: .storePack, dailyNewLimit: 5, sortIndex: 0)
        context.insert(deck)
        addCards(10, to: deck, in: context, prefix: "d")
        let logs = (0..<4).map { i in
            ReviewLog(cardId: "x\(i)", deckId: "d", rating: .good, stateBefore: .new, reviewedAt: now.addingTimeInterval(-60))
        }
        let plan = StudyPlanner.plan(decks: [deck], logs: logs, globalNewLimit: 20, now: now)
        #expect(plan.new.count == 1)
    }

    @Test func newCardsAllIgnoresLimitsAndKeepsGlobalQuota() throws {
        let context = try makeContext()
        let now = Date()
        let magazine = Deck(id: "m", name: "Enjoy English", kind: .custom, dailyNewLimit: 3, sortIndex: 0)
        magazine.newCardsAll = true
        let level = Deck(id: "l", name: "L1", kind: .storePack, dailyNewLimit: 10, sortIndex: 1)
        context.insert(magazine)
        context.insert(level)
        addCards(30, to: magazine, in: context, prefix: "m")
        addCards(10, to: level, in: context, prefix: "l")
        // 雜誌今天已經學了 8 個：不算進全部上限
        let logs = (0..<8).map { i in
            ReviewLog(cardId: "m\(i)x", deckId: "m", rating: .good, stateBefore: .new, reviewedAt: now.addingTimeInterval(-60))
        }
        let plan = StudyPlanner.plan(decks: [magazine, level], logs: logs, globalNewLimit: 5, now: now)
        #expect(plan.new.filter { $0.deck?.id == "m" }.count == 30)
        #expect(plan.new.filter { $0.deck?.id == "l" }.count == 5)

        let summary = StudyPlanner.summary(decks: [magazine, level], logs: logs, globalNewLimit: 5, now: now)
        #expect(summary.newDoneToday == 0)
        #expect(summary.all.new == 35)

        // 首頁、牌組頁用的快取數字跟 StudyPlanner 一樣
        let cached = StudySummaryCache().summary(decks: [magazine, level], logs: logs, globalNewLimit: 5, now: now)
        #expect(cached == summary)
    }

    @Test func randomOrderIsStableWithinADay() throws {
        let context = try makeContext()
        let deck = Deck(id: "r", name: "R", kind: .storePack, order: .random, dailyNewLimit: 5, sortIndex: 0)
        context.insert(deck)
        addCards(30, to: deck, in: context, prefix: "r")
        let now = Date()
        let first = StudyPlanner.plan(decks: [deck], logs: [], globalNewLimit: 20, now: now).new.map(\.id)
        let second = StudyPlanner.plan(decks: [deck], logs: [], globalNewLimit: 20, now: now.addingTimeInterval(1)).new.map(\.id)
        #expect(first == second)
        #expect(first.count == 5)
    }
}

struct DeckPauseTests {
    @Test func pauseRemembersRunMode() {
        let deck = Deck(id: "a", name: "A", kind: .storePack, mode: .reviewOnly)
        deck.isPaused = true
        #expect(deck.mode == .paused)
        #expect(deck.runMode == .reviewOnly)
        // 暫停中換成出新卡：繼續之後就是出新卡
        deck.runMode = .active
        #expect(deck.mode == .paused)
        deck.isPaused = false
        #expect(deck.mode == .active)
        deck.isPaused = true
        deck.isPaused = true
        deck.isPaused = false
        #expect(deck.mode == .active)
    }
}

struct ReviewMixTests {
    @Test func mixedSpreadsNewCardsBetweenReviews() {
        let due = ["r1", "r2", "r3", "r4"]
        #expect(StudyPlanner.arrange(due: due, new: ["n1"], mix: .mixed) == ["r1", "r2", "n1", "r3", "r4"])
        #expect(StudyPlanner.arrange(due: ["r1", "r2", "r3"], new: ["n1", "n2", "n3"], mix: .mixed) == ["r1", "n1", "r2", "n2", "r3", "n3"])
        #expect(StudyPlanner.arrange(due: [], new: ["n1", "n2"], mix: .mixed) == ["n1", "n2"])
        #expect(StudyPlanner.arrange(due: due, new: ["n1"], mix: .newOnly) == ["n1"])
        #expect(StudyPlanner.arrange(due: due, new: ["n1"], mix: .reviewOnly) == due)
        let many = StudyPlanner.arrange(due: Array(repeating: "r", count: 7), new: Array(repeating: "n", count: 20), mix: .mixed)
        #expect(many.count == 27)
        #expect(many.filter { $0 == "n" }.count == 20)
    }
}

@MainActor
struct StudySnapshotTests {
    @Test func includesLearnedCardsAndRecentLogsOnly() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Deck.self, Card.self, ReviewLog.self, CardContent.self, DeckLink.self, configurations: config)
        let context = ModelContext(container)
        let deck = Deck(id: "gsat-4", name: "學測 Level 4", kind: .storePack, dailyNewLimit: 10, sortIndex: 0)
        context.insert(deck)
        let learned = Card(id: "w:absolute", word: "absolute", zh: "完全的", sortIndex: 0)
        learned.deck = deck
        learned.state = .review
        learned.stability = 30
        learned.reps = 3
        learned.lapses = 1
        learned.lastReview = Date()
        let fresh = Card(id: "w:abandon", word: "abandon", zh: "放棄", sortIndex: 1)
        fresh.deck = deck
        context.insert(learned)
        context.insert(fresh)
        let magazine = Deck(id: "custom:m", name: "雜誌", kind: .custom, sortIndex: 1)
        context.insert(magazine)
        DeckLink.insert(deck: magazine, card: learned, sortIndex: 0, into: context)
        context.insert(ReviewLog(cardId: "w:absolute", deckId: "gsat-4", rating: .good, stateBefore: .review, scheduledDays: 6))
        context.insert(ReviewLog(cardId: "w:absolute", deckId: "gsat-4", rating: .again, stateBefore: .new,
                                 reviewedAt: Date().addingTimeInterval(-200 * 86_400)))
        try context.save()

        let snapshot = try StudySnapshot.make(context: context)
        #expect(snapshot.cards.map(\.id) == ["w:absolute"])
        #expect(snapshot.logs.count == 1)
        #expect(snapshot.decks.first?.total == 2)
        #expect(snapshot.decks.first?.new == 1)
        #expect(snapshot.decks.first?.mastered == 1)
        // 同一張卡在兩個牌組：只傳一次，decks 列出兩個
        #expect(snapshot.decks.last?.total == 1)
        #expect(snapshot.cards.first?.decks == ["gsat-4", "custom:m"])
        #expect(Set(snapshot.cardIds) == ["w:absolute", "w:abandon"])

        let body = try StudySnapshot.requestBody(code: "TestCodeTestCodeTest1234", snapshot: snapshot)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["p_code"] as? String == "TestCodeTestCodeTest1234")
        let payload = try #require(json["p_payload"] as? [String: Any])
        #expect(payload["v"] as? Int == 1)
        #expect(payload["daily_new_limit"] != nil)
        let card = try #require((payload["cards"] as? [[String: Any]])?.first)
        #expect(card["last_review"] is String)
        #expect(card["state"] as? String == "review")
        #expect(card["decks"] as? [String] == ["gsat-4", "custom:m"])
        #expect((payload["card_ids"] as? [String])?.count == 2)
    }
}

struct StatsCalculatorTests {
    @Test func heatLevels() {
        #expect(StatsCalculator.heatLevel(0, max: 10) == 0)
        #expect(StatsCalculator.heatLevel(1, max: 10) == 1)
        #expect(StatsCalculator.heatLevel(10, max: 10) == 4)
        #expect(StatsCalculator.heatLevel(5, max: 10) == 2)
    }
}

@MainActor
struct InboxImporterTests {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Deck.self, Card.self, ReviewLog.self, CardContent.self, DeckLink.self, configurations: config)
        return ModelContext(container)
    }

    private func item(_ word: String, deck: String = "第 3 課", pos: String? = "n.", libraryID: String? = nil) -> InboxItem {
        InboxItem(
            id: UUID().uuidString, deckName: deck, word: word, pos: pos, zh: "中文",
            example: "Example.", exampleZh: "例句。",
            source: libraryID == nil ? "claude" : "library", libraryWordId: libraryID
        )
    }

    @Test func createsDeckAndCards() throws {
        let context = try makeContext()
        let result = try InboxImporter.importItems([
            item("ability", libraryID: "w:ability"),
            item("photosynthesis"),
        ], into: context)
        #expect(result.added == 2)
        #expect(result.decks == ["第 3 課"])
        let decks = try context.fetch(FetchDescriptor<Deck>())
        #expect(decks.count == 1)
        #expect(decks.first?.kind == .custom)
        let cards = try context.fetch(FetchDescriptor<Card>())
        #expect(Set(cards.map(\.source)) == [.library, .claude])
        #expect(cards.contains { $0.id == "w:ability" })
        #expect(result.toastMessage == "從 Claude 匯入 2 個單字到〈第 3 課〉")
    }

    @Test func sendingTheSameWordsTwiceDoesNotDuplicate() throws {
        let context = try makeContext()
        let batch = [item("ability", libraryID: "w:ability"), item("photosynthesis"), item("Photosynthesis ")]
        let first = try InboxImporter.importItems(batch, into: context)
        #expect(first.added == 2)
        #expect(first.skipped == 1)
        let second = try InboxImporter.importItems(batch, into: context)
        #expect(second.added == 0)
        #expect(second.skipped == 3)
        #expect(try context.fetch(FetchDescriptor<Card>()).count == 2)
    }

    @Test func libraryWordAlreadyInAnotherDeckKeepsProgress() throws {
        let context = try makeContext()
        let pack = Deck(id: "gsat-1", name: "學測 Level 1", kind: .storePack, level: 1)
        context.insert(pack)
        let card = Card(id: "w:ability", word: "ability", zh: "能力")
        card.state = .review
        card.reps = 5
        card.deck = pack
        context.insert(card)

        let result = try InboxImporter.importItems([item("ability", libraryID: "w:ability"), item("photosynthesis")], into: context)
        #expect(result.added == 2)
        #expect(result.linked == 1)
        #expect(result.skipped == 0)
        #expect(result.toastMessage == "從 Claude 匯入 2 個單字到〈第 3 課〉，其中 1 個本來就在背，進度照舊")
        // 同一張卡：原本的牌組不變、進度不變，也出現在第 3 課
        #expect(card.reps == 5)
        #expect(card.deck?.id == "gsat-1")
        #expect(try context.fetch(FetchDescriptor<Card>()).count == 2)
        let lesson = try #require(try context.fetch(FetchDescriptor<Deck>()).first { $0.name == "第 3 課" })
        #expect(Set(lesson.activeCards.map(\.id)) == ["w:ability", lesson.cards.first?.id ?? ""])
        #expect(card.allDecks.map(\.id) == ["gsat-1", lesson.id])

        // 再送一次：已經在這個牌組，不會多一筆
        let again = try InboxImporter.importItems([item("ability", libraryID: "w:ability")], into: context)
        #expect(again.added == 0)
        #expect(again.skipped == 1)
        #expect(try context.fetch(FetchDescriptor<DeckLink>()).count == 1)
    }

    @Test func samePhraseDifferentPosIsKept() throws {
        let context = try makeContext()
        let result = try InboxImporter.importItems([item("record", pos: "n."), item("record", pos: "v.")], into: context)
        #expect(result.added == 2)
    }
}

struct PairingCodeTests {
    @Test func generatedCodesMatchServerFormat() {
        for _ in 0..<50 {
            let code = PairingCodeStore.generate()
            #expect(code.count == 24)
            #expect(PairingCodeStore.isValid(code))
        }
        #expect(!PairingCodeStore.isValid("short"))
        #expect(!PairingCodeStore.isValid("has space in the code xx"))
    }
}

struct GzipTests {
    private func gzip(_ text: String, withName: Bool) throws -> Data {
        let deflate = try (Data(text.utf8) as NSData).compressed(using: .zlib) as Data
        var header: [UInt8] = [0x1f, 0x8b, 0x08, withName ? 0x08 : 0x00, 0, 0, 0, 0, 0x02, 0xff]
        if withName { header += Array("level1.json".utf8) + [0] }
        return Data(header) + deflate + Data(repeating: 0, count: 8)
    }

    @Test func decompressesGzipWithAndWithoutFileName() throws {
        let json = #"{"version":2,"words":[]}"#
        #expect(try Gzip.decompress(gzip(json, withName: true)) == Data(json.utf8))
        #expect(try Gzip.decompress(gzip(json, withName: false)) == Data(json.utf8))
    }

    @Test func plainJSONPassesThrough() throws {
        let data = Data(#"{"a":1}"#.utf8)
        #expect(try Gzip.decompress(data) == data)
    }
}

struct PackParserTests {
    @Test func wordMappingFollowsSharedRules() throws {
        let level = #"""
        {"version":2,"words":[
          {"word":"record","phonetic":"/ˈrekərd/","meanings":[
            {"pos":"n.","zh":"紀錄","examples":[]},
            {"pos":"v.","zh":"記錄","examples":[{"en":"Record it.","zh":"記下來。"}]}]},
          {"word":"ability","meanings":[
            {"pos":"n.","zh":"能力","examples":[{"en":"A.","zh":"甲。"}]},
            {"pos":"n.","zh":"才能","examples":[]}]}
        ]}
        """#
        let fixes = #"{"version":3,"words":[{"word":"Dr.","meanings":[{"pos":"abbr.","zh":"醫生","examples":[]}]}]}"#
        let entries = try PackParser.entries(files: [
            (name: "fixes-level2.json", data: Data(fixes.utf8)),
            (name: "level2.json", data: Data(level.utf8)),
        ])
        #expect(entries.map(\.id) == ["w:record", "w:ability", "w:dr."])
        #expect(entries[0].pos == "n. / v.")
        #expect(entries[0].zh == "n. 紀錄\nv. 記錄")
        #expect(entries[0].example == "Record it.")
        #expect(entries[1].pos == "n.")
        #expect(entries[1].zh == "能力；才能")
        #expect(entries[2].word == "Dr.")
        #expect(entries[2].example == nil)
    }

    @Test func phrases() throws {
        let book = #"{"version":2,"format":2,"items":[{"no":1,"p":"rely on sb/sth","zh":"依賴","pos":"動詞片語","ex":"Rely on me.","exZh":"靠我。"}]}"#
        let entries = try PackParser.entries(files: [(name: "phrasebook.json", data: Data(book.utf8))])
        #expect(entries.first?.id == "p:rely on sb/sth")
        #expect(entries.first?.exampleZh == "靠我。")
        let detail = try #require(entries.first?.detail).decodedDetail()
        #expect(detail.phrase?.p == "rely on sb/sth")
        #expect(detail.word == nil)
    }

    @Test func fullDetailIsKeptAndSimilarPairsAttachToBothWords() throws {
        let level = #"""
        {"version":2,"words":[
          {"word":"abstract","forms":"abstractly","meanings":[
            {"pos":"adj.","zh":"抽象的","ext":"抽掉細節","examples":[{"en":"An abstract idea.","zh":"抽象概念。"}],
             "patterns":[{"pattern":"abstract + N","en":"abstract ideas","zh":"抽象的想法"}],
             "collocations":[{"en":"abstract art","zh":"抽象藝術","star":false},{"en":"abstract idea","zh":"抽象概念","star":true}]},
            {"pos":"n.","zh":"摘要","examples":[],"collocations":[{"en":"Abstract Idea","star":true},{"en":"write an abstract","star":true}]}],
           "synonyms":[{"word":"theoretical","note":"理論上的","example":"theoretical question","tag":["gsat"]},{"bad":1}],
           "antonyms":"concrete",
           "breakdown":[{"part":"abs-","type":"字首","gloss":"離開"}],
           "origin":"  ",
           "related":[{"word":"extract","note":"取出"}]},
          {"word":"extract","meanings":[{"pos":"v.","zh":"取出","examples":[]}]},
          {"meanings":[{"pos":"n.","zh":"沒有字"}]}
        ]}
        """#
        let similar = #"{"version":1,"pairs":[{"a":"abstract","b":"extract","diff":"差在字首","points":["abs-","ex-"],"exA":{"en":"A."}},{"a":"x"}]}"#
        let entries = try PackParser.entries(files: [
            (name: "similar-level4.json", data: Data(similar.utf8)),
            (name: "level4.json", data: Data(level.utf8)),
        ])
        #expect(entries.map(\.id) == ["w:abstract", "w:extract"])

        let detail = try #require(entries[0].detail).decodedDetail()
        let word = try #require(detail.word)
        #expect(word.forms == "abstractly")
        #expect(word.meanings.first?.ext == "抽掉細節")
        #expect(word.meanings.first?.patterns.first?.pattern == "abstract + N")
        // 常用的排前面、大小寫不同算同一個
        #expect(word.allCollocations.map(\.en) == ["abstract idea", "write an abstract", "abstract art"])
        #expect(word.synonyms.map(\.word) == ["theoretical"])
        #expect(word.antonyms.isEmpty)
        #expect(word.origin == nil)
        #expect(word.breakdown.first?.gloss == "離開")
        #expect(word.related.first?.word == "extract")
        #expect(detail.similar?.first?.diff == "差在字首")
        #expect(detail.similar?.first?.exA?.en == "A.")

        let other = try #require(entries[1].detail).decodedDetail()
        #expect(other.similar?.first?.b == "extract")
    }
}

private extension Data {
    func decodedDetail() throws -> CardDetail {
        try JSONDecoder().decode(CardDetail.self, from: self)
    }
}

@MainActor
struct PackInstallerTests {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Deck.self, Card.self, ReviewLog.self, CardContent.self, DeckLink.self, configurations: config)
        return ModelContext(container)
    }

    private func pack(version: Int) -> StorePack {
        StorePack(id: "gsat-1", kind: "word", level: 1, title: "學測 Level 1", subtitle: nil, desc: nil, author: nil,
                  official: true, version: version, words: 3, updated: nil, preview: nil, files: [])
    }

    private func entry(_ word: String, zh: String = "中文") -> LibraryEntry {
        LibraryEntry(id: Normalizer.wordID(word), word: word, pos: "n.", zh: zh, example: nil, exampleZh: nil, phonetic: nil)
    }

    @Test func updateKeepsProgressAndRetiresRemovedWords() throws {
        let context = try makeContext()
        try PackInstaller.install(pack(version: 1), entries: [entry("ability"), entry("class"), entry("front")], into: context)
        let ability = try #require(try context.fetch(FetchDescriptor<Card>()).first { $0.id == "w:ability" })
        let due = Date().addingTimeInterval(86_400 * 7)
        ability.state = .review
        ability.stability = 12
        ability.due = due
        ability.reps = 4

        let result = try PackInstaller.install(pack(version: 2), entries: [entry("ability", zh: "能力；才能"), entry("class"), entry("happen")], into: context)
        #expect(result.isUpdate)
        #expect(result.added == 1)
        #expect(result.retired == 1)
        #expect(ability.zh == "能力；才能")
        #expect(ability.stability == 12)
        #expect(ability.due == due)
        #expect(ability.reps == 4)
        let decks = try context.fetch(FetchDescriptor<Deck>())
        #expect(decks.count == 1)
        #expect(decks.first?.packVersion == 2)
        #expect(decks.first?.activeCards.count == 3)
    }

    @Test func oldContentFormatShowsAsUpdateAndReinstallFillsDetail() throws {
        let context = try makeContext()
        try PackInstaller.install(pack(version: 2), entries: [entry("ability")], into: context)
        let deck = try #require(try context.fetch(FetchDescriptor<Deck>()).first)
        let card = try #require(deck.cards.first)
        card.reps = 5
        // 模擬舊版 App 裝的牌組：沒有完整內容
        deck.contentFormat = 0
        let store = StoreModel(packs: [pack(version: 2)])
        #expect(store.status(of: pack(version: 2), decks: [deck]) == .updateAvailable)

        var withDetail = entry("ability")
        withDetail.detail = Data("{}".utf8)
        try PackInstaller.install(pack(version: 2), entries: [withDetail], into: context)
        #expect(deck.contentFormat == PackInstaller.contentFormat)
        let content = try #require(try context.fetch(FetchDescriptor<CardContent>()).first)
        #expect(content.id == "w:ability")
        #expect(content.data == Data("{}".utf8))
        #expect(CardDetail.load(for: "w:ability", in: context) == CardDetail(word: nil, phrase: nil, similar: nil))
        #expect(card.reps == 5)
        #expect(store.status(of: pack(version: 2), decks: [deck]) == .downloaded)
    }

    @Test func wordAlreadyImportedFromClaudeStaysInItsDeck() throws {
        let context = try makeContext()
        let custom = Deck(id: "custom:x", name: "第 3 課", kind: .custom)
        context.insert(custom)
        let card = Card(id: "w:ability", word: "ability", zh: "能力")
        card.reps = 3
        card.deck = custom
        context.insert(card)

        let result = try PackInstaller.install(pack(version: 1), entries: [entry("ability"), entry("class")], into: context)
        #expect(result.added == 1)
        #expect(card.deck?.id == "custom:x")
        #expect(card.reps == 3)
        #expect(try context.fetch(FetchDescriptor<Card>()).count == 2)
        // 等級牌組也看得到這個字（同一張卡）
        let level = try #require(try context.fetch(FetchDescriptor<Deck>()).first { $0.id == "gsat-1" })
        #expect(level.activeCards.count == 2)
        #expect(level.orderedActiveCards.map(\.id) == ["w:ability", "w:class"])

        // 單字包拿掉這個字：只解除連結，卡片還在第 3 課
        try PackInstaller.install(pack(version: 2), entries: [entry("class")], into: context)
        try context.save()
        #expect(level.activeCards.map(\.id) == ["w:class"])
        #expect(card.deck?.id == "custom:x")
        #expect(!card.isRetired)
    }
}

struct FSRSTests {
    private let scheduler = FSRSScheduler()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private var newCard: CardMemory {
        CardMemory(state: .new, stability: 0, difficulty: 0, due: now, lastReview: nil, reps: 0, lapses: 0)
    }

    @Test func newCardSteps() {
        let preview = scheduler.preview(newCard, now: now)
        #expect(preview[.again]?.memory.state == .learning)
        #expect(preview[.again]?.memory.due == now.addingTimeInterval(60))
        #expect(preview[.good]?.memory.due == now.addingTimeInterval(600))
        #expect(preview[.easy]?.memory.state == .review)
        #expect((preview[.easy]?.scheduledDays ?? 0) >= 1)
    }

    @Test func reviewIntervalsAreOrdered() {
        let learned = scheduler.next(scheduler.next(newCard, rating: .good, now: now).memory, rating: .good, now: now.addingTimeInterval(600))
        #expect(learned.memory.state == .review)
        let later = now.addingTimeInterval(learned.scheduledDays * 86_400)
        let preview = scheduler.preview(learned.memory, now: later)
        let hard = preview[.hard]?.scheduledDays ?? 0
        let good = preview[.good]?.scheduledDays ?? 0
        let easy = preview[.easy]?.scheduledDays ?? 0
        #expect(hard >= 1)
        #expect(hard < good)
        #expect(good < easy)
        #expect(good > learned.scheduledDays)
        #expect(preview[.again]?.memory.state == .relearning)
        #expect(preview[.again]?.memory.lapses == 1)
    }

    @Test func difficultyStaysInRange() {
        var memory = newCard
        var time = now
        for _ in 0..<20 {
            memory = scheduler.next(memory, rating: .again, now: time).memory
            time = time.addingTimeInterval(3600)
        }
        #expect(memory.difficulty <= 10)
        #expect(memory.difficulty >= 1)
        #expect(memory.stability > 0)
    }
}

struct QuizTests {
    private func quizEntries() throws -> [LibraryEntry] {
        let level = #"{"version":2,"words":[{"word":"abandon","meanings":[{"pos":"v.","zh":"放棄","examples":[{"en":"They abandoned the plan.","zh":"他們放棄了計畫。"}]}]}]}"#
        let quiz = #"""
        {"version":1,"words":[],"sentences":[
          {"id":"abandon-01","target":"abandon","chinese":"放棄","pos":"v.","contextZh":"別＿＿夢想。","referenceEn":"Do not abandon your dream.",
           "accepted":["abandon","give up"],"contextEn":"The team had to ＿＿ its practice.","contextEnZh":"球隊只好放棄練習。","acceptedEn":["abandon"]},
          {"target":"nothing","accepted":"bad"}
        ]}
        """#
        return try PackParser.entries(files: [
            (name: "quiz-level4.json", data: Data(quiz.utf8)),
            (name: "level4.json", data: Data(level.utf8)),
        ])
    }

    @Test func quizItemsAttachToTheirWord() throws {
        let entries = try quizEntries()
        #expect(entries.map(\.id) == ["w:abandon"])
        let detail = try #require(entries[0].detail).decodedDetail()
        #expect(detail.quiz?.count == 1)
        #expect(detail.quiz?.first?.accepted == ["abandon", "give up"])
    }

    @Test func buildsQuestionsAndChecksAnswers() throws {
        let entries = try quizEntries()
        let detail = try #require(entries[0].detail).decodedDetail()
        let card = Card(id: "w:abandon", word: "abandon", pos: "v.", zh: "放棄")

        let zhToEn = try #require(QuizBuilder.question(kind: .zhToEn, card: card, detail: detail))
        #expect(zhToEn.prompt == "別＿＿夢想。")
        #expect(QuizBuilder.isCorrect("Abandon ", for: zhToEn))
        #expect(QuizBuilder.isCorrect("abandoned", for: zhToEn))
        #expect(QuizBuilder.isCorrect("give  up", for: zhToEn))
        #expect(!QuizBuilder.isCorrect("abandonment", for: zhToEn))
        #expect(zhToEn.letterHint == "a _ _ _ _ _ _")

        let cloze = try #require(QuizBuilder.question(kind: .cloze, card: card, detail: detail))
        #expect(cloze.prompt == "The team had to ＿＿ its practice.")
        #expect(!QuizBuilder.isCorrect("abandoned", for: cloze))

        // 沒有題目的字：用例句挖空，答案是句子裡的寫法
        var noQuiz = detail
        noQuiz.quiz = nil
        let fromExample = try #require(QuizBuilder.question(kind: .cloze, card: card, detail: noQuiz))
        #expect(fromExample.prompt == "They ＿＿ the plan.")
        #expect(fromExample.answers == ["abandoned"])
    }

    @Test func phraseClozeBlanksEachChunk() throws {
        let card = Card(id: "p:not only ... but also", word: "not only ... but also", zh: "不但…而且",
                        example: "She is not only smart but also kind.")
        let question = try #require(QuizBuilder.question(kind: .phrase, card: card, detail: nil))
        #expect(question.prompt == "She is ＿＿ smart ＿＿ kind.")
        #expect(question.answers == ["not only but also"])
        #expect(question.letterHint == "n _ _   o _ _ _   b _ _   a _ _ _")
    }
}

struct PatternTests {
    @Test func anchorsComeFromTheFormula() {
        #expect(Highlighter.anchors(fromPattern: "It is not until + 時間／子句 + that + S + V") == ["it is not until", "that"])
        #expect(Highlighter.anchors(fromPattern: "S + make it a rule to + V") == ["make it a rule to"])
    }

    @Test func anchorsMatchOtherTenses() throws {
        let highlighter = Highlighter(anchors: ["it is not until", "that"])
        let text = "It was not until the 1990s that the internet became popular."
        let regex = try #require(highlighter.regex)
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        #expect(matches.map { (text as NSString).substring(with: $0.range) } == ["It was not until", "that"])
    }

    @MainActor
    @Test func importsPatternsIntoTheirOwnDeck() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Deck.self, Card.self, ReviewLog.self, CardContent.self, DeckLink.self, configurations: config)
        let context = ModelContext(container)
        let json = #"""
        [{"id":"1","deck_name":"第 3 課","word":"It is not until + 時間 + that + S + V","pos":null,"zh":"直到…才…",
          "example":"It was not until 1990 that it changed.","example_zh":"直到 1990 年才改變。","source":"library",
          "library_word_id":"pt:it is not until|that","kind":"pattern",
          "detail":{"pattern":"It is not until + 時間 + that + S + V","zh":"直到…才…","anchors":["it is not until","that"],
                    "slots":[{"slot":"時間","accepts":"時間名詞","examples":["1990"]}],"examples":[{"en":"It was not until 1990 that it changed."}]}},
         {"id":"2","deck_name":"第 3 課","word":"ability","pos":"n.","zh":"能力","example":null,"example_zh":null,
          "source":"library","library_word_id":"w:ability","detail":"壞掉的"}]
        """#
        let items = try JSONDecoder().decode([InboxItem].self, from: Data(json.utf8))
        #expect(items.count == 2)
        #expect(items[1].detail == nil)

        let result = try InboxImporter.importItems(items, into: context)
        #expect(result.added == 2)
        #expect(result.patterns == 1)
        #expect(result.toastMessage == "從 Claude 匯入 1 個單字和 1 個句型到〈第 3 課〉")

        let decks = try context.fetch(FetchDescriptor<Deck>())
        #expect(decks.count == 2)
        #expect(Set(decks.map(\.category)) == [.word, .pattern])

        let detail = try #require(CardDetail.load(for: "pt:it is not until|that", in: context))
        #expect(detail.pattern?.slots.first?.slot == "時間")
        #expect(DetailTab.available(for: detail) == [.structure, .examples])

        // 再送一次同一個句型：不重複，內容更新
        let again = try InboxImporter.importItems([items[0]], into: context)
        #expect(again.added == 0)
        #expect(again.skipped == 1)
    }
}

@MainActor
struct HandoutTests {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Deck.self, Card.self, ReviewLog.self, CardContent.self, DeckLink.self, configurations: config)
        return ModelContext(container)
    }

    @Test func letterHintKeepsSbAndCapsLength() {
        #expect(HandoutHTML.letterHint("give up") == "g _ _ _   u _")
        #expect(HandoutHTML.letterHint("take care of sb") == "t _ _ _   c _ _ _   o _   sb")
        #expect(HandoutHTML.letterHint("internationalization").filter { $0 == "_" }.count == 9)
    }

    @Test func underlinesDifferentLetters() {
        let (a, b) = HandoutHTML.underlinedDifference("affect", "effect")
        #expect(a == "<u>a</u>ffect")
        #expect(b == "<u>e</u>ffect")
    }

    @Test func weakestRangeSkipsNewCardsAndPutsWeakFirst() throws {
        let context = try makeContext()
        let now = Date()
        let deck = Deck(id: "gsat-3", name: "學測 Level 3", kind: .storePack, level: 3)
        context.insert(deck)
        for (id, stability) in [("w:strong", 60.0), ("w:weak", 1.0), ("w:new", 0.0)] {
            let card = Card(id: id, word: String(id.dropFirst(2)), zh: "字")
            card.deck = deck
            if stability > 0 {
                card.state = .review
                card.stability = stability
                card.lastReview = now.addingTimeInterval(-5 * 86_400)
            }
            context.insert(card)
        }
        try context.save()

        let entries = try HandoutBuilder.entries(HandoutOptions(range: .weakest), context: context, now: now)
        #expect(entries.map(\.card.id) == ["w:weak", "w:strong"])
        #expect(entries.first?.levelText == "L3")
        #expect(entries.first?.memoryText.count == 5)
    }

    @Test func testSheetNeverPrintsTheAnswerInTheQuestion() throws {
        let context = try makeContext()
        let deck = Deck(id: "custom:x", name: "第 3 課", kind: .custom)
        context.insert(deck)
        let card = Card(id: "claude:1", word: "abandon", pos: "v.", zh: "放棄",
                        example: "They abandoned the plan after a week.", exampleZh: "他們一週後放棄了計畫。", source: .claude)
        card.deck = deck
        context.insert(card)
        try context.save()

        var options = HandoutOptions(kind: .test, range: .deck, deckIDs: ["custom:x"])
        let entries = try HandoutBuilder.entries(options, context: context)
        let html = HandoutHTML.document(entries: entries, options: options, rangeTitle: "第 3 課")
        // 答案只在右邊折起來的那一欄
        let key = try #require(html.firstRange(of: #/<div class="key[^"]*">[^<]*</div>/#))
        #expect(html[key].contains("abandon"))
        var question = html
        question.removeSubrange(key)
        #expect(!question.lowercased().contains("abandon"))
        #expect(question.contains("They \(HandoutHTML.blank) the plan"))
        #expect(question.contains("a _ _ _ _ _ _"))

        options.kind = .notes
        let notes = HandoutHTML.document(entries: entries, options: options, rangeTitle: "第 3 課")
        #expect(notes.contains("They <b>abandoned</b> the plan"))
        #expect(notes.contains("第 3 課 · 1 字"))
        // 印成 PDF 時透明會變黑，樣式不能有透明
        #expect(!notes.contains("transparent") && !notes.contains("rgba") && !notes.contains("gradient"))

        // 速查表照熟悉度分組：還沒背過的是新字
        options.kind = .sheet
        let sheet = HandoutHTML.document(entries: entries, options: options, rangeTitle: "第 3 課")
        #expect(sheet.contains("新字<span>1 字</span>"))
        #expect(!sheet.contains("還不熟"))
    }

    /// 好幾個牌組照牌組順序接起來；印過的字預設跳過，選了才印
    @Test func skipsPrintedWordsUnlessIncluded() throws {
        let context = try makeContext()
        let first = Deck(id: "custom:a", name: "第 1 課", kind: .custom, sortIndex: 0)
        let second = Deck(id: "custom:b", name: "第 2 課", kind: .custom, sortIndex: 1)
        context.insert(first)
        context.insert(second)
        for (index, (id, deck)) in [("claude:1", first), ("claude:2", first), ("claude:3", second)].enumerated() {
            let card = Card(id: id, word: "word\(index)", zh: "字")
            card.deck = deck
            card.sortIndex = index
            context.insert(card)
        }
        try context.save()

        let history = PrintHistory(url: nil)
        history.record(["claude:1"])
        var options = HandoutOptions(kind: .notes, range: .deck, deckIDs: ["custom:b", "custom:a"], count: 30)

        let entries = try HandoutBuilder.entries(options, context: context, printed: history.printedIDs)
        #expect(entries.map(\.card.id) == ["claude:2", "claude:3"])
        let tally = try HandoutBuilder.tally(options, context: context, printed: history.printedIDs)
        #expect(tally == HandoutTally(matched: 3, printed: 1, willPrint: 2))
        #expect(HandoutBuilder.rangeTitle(options, context: context) == "第 1 課、第 2 課")

        options.includePrinted = true
        options.count = 2
        #expect(try HandoutBuilder.entries(options, context: context, printed: history.printedIDs).map(\.card.id) == ["claude:1", "claude:2"])

        // 對折小書：同一份 HTML 加上 bk、字縮小
        options.paper = .booklet
        let html = HandoutHTML.document(entries: entries, options: options, rangeTitle: "第 1 課")
        #expect(html.contains("<body class=\"bk\">"))
        #expect(html.contains("zoom: 0.68"))
    }

    /// 騎馬釘頁序：8 頁 → 第 1 張正面 8|1、反面 2|7，第 2 張正面 6|3、反面 4|5；不滿 4 的倍數補空白
    @Test func bookletPutsPagesInFoldingOrder() {
        typealias Side = BookletImposer.Side
        #expect(BookletImposer.sides(pageCount: 8) == [
            Side(leading: 7, trailing: 0), Side(leading: 1, trailing: 6),
            Side(leading: 5, trailing: 2), Side(leading: 3, trailing: 4),
        ])
        #expect(BookletImposer.sides(pageCount: 3) == [
            Side(leading: nil, trailing: 0), Side(leading: 1, trailing: 2),
        ])
        #expect(BookletImposer.sides(pageCount: 0).isEmpty)
        // 每一頁剛好出現一次
        let pages = BookletImposer.sides(pageCount: 10).flatMap { [$0.leading, $0.trailing] }.compactMap { $0 }
        #expect(pages.sorted() == Array(0..<10))
    }

    @Test func printHistoryUndoesLastBatchAndPersists() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "print-history-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let old = Date(timeIntervalSince1970: 1_000)
        let history = PrintHistory(url: url)
        history.record(["w:a", "w:b"], at: old)
        history.record(["w:b", "w:c", "w:c"], at: Date())
        #expect(history.count == 3)
        #expect(history.lastBatchCount == 2)

        history.undoLast()
        // w:b 回到上一次印的時間，w:c 變回沒印過
        #expect(history.printedAt("w:b") == old)
        #expect(!history.contains("w:c"))
        #expect(history.lastBatchCount == 0)

        let reloaded = PrintHistory(url: url)
        #expect(reloaded.printedIDs == ["w:a", "w:b"])
        reloaded.reset()
        #expect(PrintHistory(url: url).count == 0)
    }
}

@MainActor
struct ReminderAndWidgetTests {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Deck.self, Card.self, ReviewLog.self, CardContent.self, DeckLink.self, configurations: config)
        return ModelContext(container)
    }

    /// A 牌組：3 張新卡、2 張複習卡（一張已到期、一張 5 小時後到期）；B 牌組暫停
    private func seed(_ context: ModelContext, now: Date) throws -> [Deck] {
        let a = Deck(id: "a", name: "A", kind: .storePack, dailyNewLimit: 2, sortIndex: 0)
        let b = Deck(id: "b", name: "B", kind: .storePack, sortIndex: 1)
        b.mode = .paused
        context.insert(a)
        context.insert(b)
        for i in 0..<5 {
            let card = Card(id: "a\(i)", word: "a\(i)", zh: "字", sortIndex: i)
            card.deck = a
            if i >= 3 {
                card.state = .review
                card.due = now.addingTimeInterval(i == 3 ? -60 : 5 * 3600)
            }
            context.insert(card)
        }
        let paused = Card(id: "b0", word: "b0", zh: "字")
        paused.deck = b
        paused.state = .review
        paused.due = now.addingTimeInterval(-60)
        context.insert(paused)
        try context.save()
        return [a, b]
    }

    @Test func forecastMatchesPlannerAtEveryTime() throws {
        let context = try makeContext()
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 9))!
        let decks = try seed(context, now: now)
        let forecast = StudyForecast.load(context: context, now: now, calendar: calendar)
        for hours in [0, 4, 6, 20] {
            let date = now.addingTimeInterval(Double(hours) * 3600)
            let expected = StudyPlanner.summary(decks: decks, logs: [], globalNewLimit: forecast.newLimit, now: date, calendar: calendar).all
            #expect(forecast.counts(at: date, calendar: calendar) == expected)
        }
        #expect(forecast.counts(at: now, calendar: calendar) == StudyCounts(due: 1, new: 2))
        #expect(forecast.counts(at: now.addingTimeInterval(6 * 3600), calendar: calendar) == StudyCounts(due: 2, new: 2))
    }

    @Test func remindersSkipPastTimesAndFreeDays() throws {
        let context = try makeContext()
        let calendar = Calendar(identifier: .gregorian)
        // 晚上 10 點：今天 9 點的提醒已經過了
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 22))!
        _ = try seed(context, now: now)
        let forecast = StudyForecast.load(context: context, now: now, calendar: calendar)
        let plan = ReminderScheduler.plan(forecast: forecast, reminderSeconds: 21 * 3600, now: now, calendar: calendar)
        #expect(plan.count == ReminderScheduler.days - 1)
        #expect(calendar.component(.day, from: plan[0].0) == 18)
        #expect(calendar.component(.hour, from: plan[0].0) == 21)

        // 沒有要背的字就不排
        let empty = StudyForecast(decks: [], todayLogs: [], newLimit: 20, now: now)
        #expect(ReminderScheduler.plan(forecast: empty, reminderSeconds: 21 * 3600, now: now, calendar: calendar).isEmpty)
    }

    @Test func reminderMessages() {
        #expect(ReminderScheduler.message(StudyCounts(due: 12, new: 0)) == "還有 12 張要複習")
        #expect(ReminderScheduler.message(StudyCounts(due: 0, new: 5)) == "今天的 5 個新字還沒背")
        #expect(ReminderScheduler.message(StudyCounts(due: 3, new: 5)) == "還有 3 張要複習、5 個新字")
    }

    @Test func widgetTimelineAndEntries() throws {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 9, minute: 30))!
        let times = HomeWidgetPublisher.times(after: now, calendar: calendar)
        #expect(times.first == now)
        #expect(times.count == 14)
        #expect(times.contains(calendar.date(from: DateComponents(year: 2026, month: 11, day: 18))!))

        let entry = HomeWidgetPublisher.entry(counts: StudyCounts(due: 30, new: 10), date: now, done: 10, streak: 4)
        #expect(entry.value == 40.formatted())
        #expect(entry.subtitle == "複習 30 · 新字 10")
        #expect(entry.details == ["連續 4 天", "今天背了 10 張"])
        #expect(entry.progress == 0.2)
        #expect(HomeWidgetPublisher.entry(counts: StudyCounts(), date: now, done: 0, streak: 0).caption == "今天背完了")
    }

    @Test func widgetSnapshotRoundTripsAndOpensTheApp() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = LCWidgetSnapshot(
            appName: "EnRecall", bundleName: "EnRecall.app", containerName: "ABC", lcScheme: "livecontainer2",
            updatedAt: now,
            entries: [.init(date: now.addingTimeInterval(3600), value: "5"), .init(date: now, value: "9")])
        let data = try LCWidgetSnapshot.encoder.encode(snapshot)
        let decoded = try LCWidgetSnapshot.decoder.decode(LCWidgetSnapshot.self, from: data)
        #expect(decoded == snapshot)
        #expect(decoded.entry(at: now.addingTimeInterval(60))?.value == "9")
        #expect(decoded.entry(at: now.addingTimeInterval(7200))?.value == "5")
        let url = try #require(decoded.launchURL)
        #expect(url.scheme == "livecontainer2")
        #expect(url.host == "livecontainer-launch")
        #expect(url.query?.contains("bundle-name=EnRecall.app") == true)
    }
}

@MainActor
struct LookalikeTests {
    private func entry(_ word: String, _ zh: String) -> LookalikeIndex.Entry {
        LookalikeIndex.Entry(word: word, key: word.lowercased(), zh: zh)
    }

    @Test func editDistanceCountsSwapsAsOneStep() {
        #expect(LookalikeIndex.distance(Array("adopt"), Array("adapt"), cutoff: 2) == 1)
        #expect(LookalikeIndex.distance(Array("adopt"), Array("adult"), cutoff: 2) == 2)
        #expect(LookalikeIndex.distance(Array("form"), Array("from"), cutoff: 2) == 1)
        #expect(LookalikeIndex.distance(Array("adopt"), Array("banana"), cutoff: 2) == nil)
    }

    @Test func findsSpellingLookalikes() {
        let index = LookalikeIndex(entries: [
            entry("adapt", "v. 適應；改編"),
            entry("adult", "n. 成人"),
            entry("apple", "n. 蘋果"),
            entry("adopt", "v. 採用；領養"),
            entry("table", "n. 桌子"),
        ])
        let card = Card(id: "w:adopt", word: "adopt", zh: "採用")
        let result = index.lookalikes(for: card, detail: nil)
        #expect(result.map(\.word) == ["adapt", "adult"])
        #expect(result.first?.zh == "適應")
        #expect(result.first?.differing == [2])
    }

    @Test func shortGlossKeepsFirstSense() {
        #expect(LookalikeIndex.shortGloss("v. 適應；改編") == "適應")
        #expect(LookalikeIndex.shortGloss("成人, 大人") == "成人")
        #expect(LookalikeIndex.shortGloss("  ") == nil)
    }
}

struct PhraseSpotterTests {
    private func matches(_ pattern: String?, _ sentence: String) -> Bool {
        guard let pattern, let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        return regex.firstMatch(in: sentence, range: NSRange(location: 0, length: (sentence as NSString).length)) != nil
    }

    @Test func phrasesMatchInflectionsAndPlaceholders() {
        #expect(matches(PhraseSpotter.phraseRegex("look forward to sth"), "I am looking forward to the trip."))
        #expect(matches(PhraseSpotter.phraseRegex("be fond of sth"), "I'm fond of old movies."))
        #expect(matches(PhraseSpotter.phraseRegex("keep sb from doing sth"), "The rain kept us from going out."))
        #expect(matches(PhraseSpotter.phraseRegex("take sth into account"), "They took the weather into account."))
        #expect(!matches(PhraseSpotter.phraseRegex("look forward to sth"), "Look at the forward area."))
    }

    @Test func singleWordPhrasesAreSkipped() {
        #expect(PhraseSpotter.phraseRegex("sth else") == nil)
    }

    @Test func patternsNeedAnchorsInOrder() {
        let pattern = PhraseSpotter.patternRegex(anchors: ["it is not until", "that"])
        #expect(matches(pattern, "It was not until midnight that he finished his report."))
        #expect(!matches(pattern, "That was not until midnight."))
    }

    @Test func joinsHyphenatedLines() {
        #expect(PhraseSpotter.joinLines(["He looked for infor-", "mation about it."]) == "He looked for information about it.")
    }
}
