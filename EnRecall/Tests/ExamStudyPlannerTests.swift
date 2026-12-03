import Testing
import Foundation
import SwiftData
@testable import EnRecall

@MainActor
struct ExamStudyPlannerTests {
    /// 跟 App 一樣用使用者本機的日曆（日界線）
    private let calendar = Calendar.current

    /// 2026-12-03 10:00（本機時間）
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 10)) ?? Date()
    }

    private func day(_ offset: Int, from date: Date? = nil) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: date ?? now)) ?? now
    }

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Deck.self, Card.self, ReviewLog.self, CardContent.self, DeckLink.self, configurations: config)
        return ModelContext(container)
    }

    private func makeExam(_ context: ModelContext, examIn days: Int, id: String = "custom:exam") -> Deck {
        let deck = Deck(id: id, name: "小考", kind: .custom, sortIndex: 0)
        deck.studyPurpose = .exam
        deck.examSource = .tutor
        deck.examDate = day(days)
        context.insert(deck)
        return deck
    }

    private func makeCards(_ count: Int, in context: ModelContext, prefix: String = "w") -> [Card] {
        let home = Deck(id: "gsat-\(prefix)", name: "Level", kind: .storePack, sortIndex: 9)
        context.insert(home)
        return (0..<count).map { i in
            let card = Card(id: "\(prefix):\(i)", word: "\(prefix)\(i)", zh: "字", sortIndex: i)
            card.deck = home
            context.insert(card)
            return card
        }
    }

    // MARK: 純數字

    @Test func quotasSpreadRemainderToEarlierDays() {
        #expect(ExamStudyPlanner.quotas(count: 10, days: 3) == [4, 3, 3])
        #expect(ExamStudyPlanner.quotas(count: 11, days: 3) == [4, 4, 3])
        #expect(ExamStudyPlanner.quotas(count: 2, days: 4) == [1, 1, 0, 0])
        #expect(ExamStudyPlanner.quotas(count: 0, days: 3) == [0, 0, 0])
        // 沒有日子：不做除法
        #expect(ExamStudyPlanner.quotas(count: 5, days: 0).isEmpty)
    }

    @Test func availableDaysExcludeExamDay() {
        let days = ExamStudyPlanner.availableDays(now: now, examDate: day(3), calendar: calendar)
        #expect(days == [day(0), day(1), day(2)])
        // 考試日當天、已過：沒有可以排的日子
        #expect(ExamStudyPlanner.availableDays(now: now, examDate: day(0), calendar: calendar).isEmpty)
        #expect(ExamStudyPlanner.availableDays(now: now, examDate: day(-2), calendar: calendar).isEmpty)
        #expect(ExamStudyPlanner.availableDays(now: now, examDate: nil, calendar: calendar).isEmpty)
        // 明天考：只有今天
        #expect(ExamStudyPlanner.availableDays(now: now, examDate: day(1), calendar: calendar) == [day(0)])
    }

    @Test func distributeKeepsOrder() {
        let dates = ExamStudyPlanner.distribute(count: 10, over: [day(0), day(1), day(2)])
        #expect(dates == Array(repeating: day(0), count: 4) + Array(repeating: day(1), count: 3) + Array(repeating: day(2), count: 3))
        #expect(ExamStudyPlanner.distribute(count: 3, over: []) == [nil, nil, nil])
    }

    @Test func sections() {
        let s = { (date: Date?, done: Date?) in ExamStudyPlanner.section(scheduled: date, completedAt: done, now: now, calendar: calendar) }
        #expect(s(day(0), nil) == .today)
        #expect(s(day(-1), nil) == .overdue)
        #expect(s(day(2), nil) == .upcoming)
        #expect(s(nil, nil) == .unscheduled)
        #expect(s(day(-1), now) == .completed)
        #expect(s(nil, now) == .completed)
    }

    @Test func previewForReschedule() {
        let preview = ExamStudyPlanner.preview(count: 10, now: now, examDate: day(3), calendar: calendar)
        #expect(preview.days == 3)
        #expect(preview.minPerDay == 3)
        #expect(preview.maxPerDay == 4)
        #expect(preview.firstDay == day(0))
        #expect(preview.lastDay == day(2))
        let none = ExamStudyPlanner.preview(count: 4, now: now, examDate: day(0), calendar: calendar)
        #expect(none.days == 0)
        #expect(none.maxPerDay == 0)
    }

    // MARK: 清單

    /// 規劃書 M2 驗收：10 個字、3 個可以排的日子 → 4／3／3；跳過一天後，逾期的留在原區，今天的數量不變
    @Test func tenWordsThreeDaysThenSkipADay() throws {
        let context = try makeContext()
        let exam = makeExam(context, examIn: 3)
        let cards = makeCards(10, in: context)
        #expect(ExamAssignments.add(cards, to: exam, in: context, now: now) == 10)
        try context.save()

        let links = ExamAssignments.links(of: exam, in: context).sorted { $0.sortIndex < $1.sortIndex }
        #expect(links.count == 10)
        let perDay = Dictionary(grouping: links.compactMap(\.scheduledDate), by: { $0 }).mapValues(\.count)
        #expect(perDay[day(0)] == 4)
        #expect(perDay[day(1)] == 3)
        #expect(perDay[day(2)] == 3)
        #expect(perDay[day(3)] == nil)
        // 依清單順序：前 4 個在今天
        #expect(links.prefix(4).allSatisfy { $0.scheduledDate == day(0) })

        // 今天背了 1 個（只完成這份清單的任務）
        links[0].assignmentCompletedAt = now
        var counts = ExamStudyPlanner.counts(of: exam, now: now, calendar: calendar)
        #expect(counts.today == 3)
        #expect(counts.completed == 1)
        #expect(counts.upcoming == 6)

        // 隔天沒打開，後天才打開：昨天、前天的留在逾期，今天只有今天排的那些
        let later = day(2).addingTimeInterval(9 * 3600)
        counts = ExamStudyPlanner.counts(of: exam, now: later, calendar: calendar)
        #expect(counts.overdue == 3 + 3)
        #expect(counts.today == 3)
        #expect(counts.unscheduled == 0)
        // 打開畫面、算數字不會重排
        #expect(links[1].scheduledDate == day(0))
    }

    @Test func lateAdditionsOnlyUseRemainingDays() throws {
        let context = try makeContext()
        let exam = makeExam(context, examIn: 3)
        let cards = makeCards(8, in: context)
        ExamAssignments.add(Array(cards.prefix(6)), to: exam, in: context, now: now)
        try context.save()
        let before = Dictionary(uniqueKeysWithValues: ExamAssignments.links(of: exam, in: context).map { ($0.key, $0.scheduledDate) })

        // 隔天再加 2 個：只排到明天、後天，原本的日期不動
        let tomorrow = day(1).addingTimeInterval(8 * 3600)
        #expect(ExamAssignments.add(Array(cards.suffix(2)), to: exam, in: context, now: tomorrow) == 2)
        try context.save()
        let links = ExamAssignments.links(of: exam, in: context)
        for link in links where before[link.key] != nil {
            #expect(link.scheduledDate == before[link.key] ?? nil)
        }
        let added = links.filter { before[$0.key] == nil }
        #expect(added.count == 2)
        #expect(Set(added.compactMap(\.scheduledDate)) == [day(1), day(2)])

        // 同一張卡再加一次：不重複
        #expect(ExamAssignments.add([cards[0]], to: exam, in: context, now: tomorrow) == 0)
        #expect(ExamAssignments.links(of: exam, in: context).count == 8)
    }

    @Test func examDayOrPastLeavesWordsUnscheduled() throws {
        let context = try makeContext()
        let today = makeExam(context, examIn: 0, id: "custom:today")
        let past = makeExam(context, examIn: -1, id: "custom:past")
        let cards = makeCards(3, in: context)
        ExamAssignments.add(cards, to: today, in: context, now: now)
        ExamAssignments.add(cards, to: past, in: context, now: now)
        try context.save()
        #expect(ExamAssignments.links(of: today, in: context).allSatisfy { $0.scheduledDate == nil })
        #expect(ExamStudyPlanner.counts(of: today, now: now, calendar: calendar).unscheduled == 3)
        #expect(ExamStudyPlanner.counts(of: past, now: now, calendar: calendar).unscheduled == 3)
        #expect(ExamStudyPlanner.counts(of: past, now: now, calendar: calendar).today == 0)
    }

    @Test func emptyListAndZeroWords() throws {
        let context = try makeContext()
        let exam = makeExam(context, examIn: 3)
        #expect(ExamAssignments.add([], to: exam, in: context, now: now) == 0)
        ExamAssignments.planNewList(exam, in: context, now: now)
        #expect(ExamStudyPlanner.counts(of: exam, now: now, calendar: calendar) == ExamStudyPlanner.Counts())
    }

    @Test func rescheduleKeepsCompletedAndRespreadsTheRest() throws {
        let context = try makeContext()
        let exam = makeExam(context, examIn: 3)
        let cards = makeCards(7, in: context)
        ExamAssignments.add(cards, to: exam, in: context, now: now)
        try context.save()
        let links = ExamAssignments.links(of: exam, in: context).sorted { $0.sortIndex < $1.sortIndex }
        links[0].assignmentCompletedAt = now
        let completedDay = links[0].scheduledDate

        // 三天後才打開（逾期一堆），考試延到再五天後，使用者確認重新安排
        let later = day(3).addingTimeInterval(3600)
        exam.examDate = day(5, from: later)
        #expect(ExamAssignments.reschedulePreview(exam, examDate: exam.examDate, now: later).count == 6)
        ExamAssignments.reschedule(exam, in: context, now: later)
        #expect(links[0].scheduledDate == completedDay)
        #expect(links[0].assignmentCompletedAt == now)
        let rest = links.dropFirst()
        #expect(rest.allSatisfy { ($0.scheduledDate ?? .distantPast) >= day(0, from: later) })
        let counts = ExamStudyPlanner.counts(of: exam, now: later, calendar: calendar)
        #expect(counts.overdue == 0)
        #expect(counts.today == 2)
        #expect(counts.completed == 1)
    }

    /// 從 Claude 匯入時就建在清單裡的字（清單自己的卡）也有連結、排得到日期，不改卡片 ID
    @Test func ownCardsGetLinksWithoutNewIDs() throws {
        let context = try makeContext()
        let exam = makeExam(context, examIn: 2)
        for i in 0..<3 {
            let card = Card(id: "claude:\(i)", word: "c\(i)", zh: "字", source: .claude, sortIndex: i)
            card.deck = exam
            context.insert(card)
        }
        try context.save()
        ExamAssignments.planNewList(exam, in: context, now: now)
        try context.save()
        let links = ExamAssignments.links(of: exam, in: context)
        #expect(Set(links.compactMap { $0.card?.id }) == ["claude:0", "claude:1", "claude:2"])
        #expect(links.allSatisfy { $0.scheduledDate != nil })
        #expect(try context.fetchCount(FetchDescriptor<Card>()) == 3)
        // 清單自己的卡不算「連過來的」：不能從清單移出
        let card = try #require(exam.cards.first)
        #expect(!exam.isLinked(card))
        #expect(exam.allCards.count == 3)
    }

    @Test func importIntoExamListSchedulesNewWords() throws {
        let context = try makeContext()
        let exam = makeExam(context, examIn: 2)
        exam.name = "雜誌小考"
        try context.save()
        let items = ["alpha", "beta", "gamma"].map {
            InboxItem(id: UUID().uuidString, deckName: "雜誌小考", word: $0, pos: "n.", zh: "字", example: nil, exampleZh: nil,
                      source: "claude", libraryWordId: nil)
        }
        _ = try InboxImporter.importItems(items, into: context, now: now)
        let links = ExamAssignments.links(of: exam, in: context)
        #expect(links.count == 3)
        #expect(links.allSatisfy { $0.scheduledDate != nil })
    }

    /// 同一張卡在兩份清單：完成狀態各自分開
    @Test func completionIsPerList() throws {
        let context = try makeContext()
        let a = makeExam(context, examIn: 3, id: "custom:a")
        let b = makeExam(context, examIn: 3, id: "custom:b")
        let cards = makeCards(1, in: context)
        ExamAssignments.add(cards, to: a, in: context, now: now)
        ExamAssignments.add(cards, to: b, in: context, now: now)
        try context.save()
        ExamAssignments.links(of: a, in: context).first?.assignmentCompletedAt = now
        #expect(ExamStudyPlanner.counts(of: a, now: now, calendar: calendar).completed == 1)
        #expect(ExamStudyPlanner.counts(of: b, now: now, calendar: calendar).completed == 0)
        #expect(ExamStudyPlanner.counts(of: b, now: now, calendar: calendar).today == 1)
    }
}

struct ReviewSessionStoreTests {
    private func makeStore() -> ReviewSessionStore {
        let name = "test-\(UUID().uuidString)"
        return ReviewSessionStore(defaults: UserDefaults(suiteName: name) ?? .standard)
    }

    @Test func savesLoadsAndClearsPerDeck() {
        let store = makeStore()
        let snapshot = ReviewSessionSnapshot(deckID: "custom:a", scope: .examToday, limit: 5,
                                             cardIDs: ["w:1", "w:2", "w:3"], cursor: 1, updatedAt: Date())
        store.save(snapshot)
        #expect(store.load(deckID: "custom:a") == snapshot)
        #expect(store.load(deckID: "custom:b") == nil)
        #expect(store.load(deckID: "custom:a")?.remainingIDs == ["w:2", "w:3"])

        // 背完：清掉
        var done = snapshot
        done.cursor = 3
        store.save(done)
        #expect(store.load(deckID: "custom:a") == nil)

        store.save(snapshot)
        store.clear(deckID: "custom:a")
        #expect(store.load(deckID: "custom:a") == nil)
    }

    @Test func resumeSkipsRemovedAndDuplicateCards() {
        let snapshot = ReviewSessionSnapshot(deckID: "custom:a", scope: .examOverdue, limit: nil,
                                             cardIDs: ["w:1", "w:2", "w:3", "w:3", "w:4"], cursor: 1, updatedAt: Date())
        let resumed = ReviewSessionStore.resumable(snapshot) { $0 != "w:2" }
        #expect(resumed.cardIDs == ["w:3", "w:4"])
        #expect(resumed.cursor == 0)
        #expect(resumed.scope == .examOverdue)
    }
}
