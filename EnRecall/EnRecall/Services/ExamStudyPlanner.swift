import Foundation
import SwiftData

/// 考前清單的排程：只決定清單裡每個字排在哪一天（`DeckLink.scheduledDate`），
/// 複習間隔、到期仍然是 FSRS（`StudyPlanner`／`FSRSScheduler`）的事。
///
/// 規則：
/// - 可以排的日子是今天到考試前一天（含）；考試日當天不排新字
/// - N 個字分到 D 天：每天 N / D 個，多出來的 N % D 個由比較早的日子各多分一個
/// - 只排還沒排（nil）、還沒完成的字；已經排好的日期不會因為打開畫面而變動，逾期的字留在原本那天
/// - 沒有可以排的日子（考試日已到或已過）：維持「尚未安排」
/// - 改考試日時，只有使用者確認了才把未完成的字重新平均
enum ExamStudyPlanner {
    /// 清單裡一個字現在在哪一區
    enum Section: String, Codable, CaseIterable, Identifiable {
        /// 排在今天、還沒背
        case today
        /// 排在今天以前、還沒背（留在原本那天，不併進今天）
        case overdue
        /// 還沒排日期
        case unscheduled
        /// 排在之後
        case upcoming
        /// 這份清單的任務已經完成
        case completed

        var id: String { rawValue }

        var title: String {
            switch self {
            case .today: "今日新進度"
            case .overdue: "逾期未背"
            case .unscheduled: "尚未安排"
            case .upcoming: "之後的進度"
            case .completed: "已完成"
            }
        }

        /// 可以從這區開始背（3／5／專注）
        var isStudyable: Bool { self != .completed }
    }

    struct Counts: Equatable {
        var today = 0
        var overdue = 0
        var unscheduled = 0
        var upcoming = 0
        var completed = 0

        var total: Int { today + overdue + unscheduled + upcoming + completed }
        var remaining: Int { total - completed }

        subscript(section: Section) -> Int {
            switch section {
            case .today: today
            case .overdue: overdue
            case .unscheduled: unscheduled
            case .upcoming: upcoming
            case .completed: completed
            }
        }

        mutating func add(_ section: Section) {
            switch section {
            case .today: today += 1
            case .overdue: overdue += 1
            case .unscheduled: unscheduled += 1
            case .upcoming: upcoming += 1
            case .completed: completed += 1
            }
        }

        static func + (lhs: Counts, rhs: Counts) -> Counts {
            Counts(today: lhs.today + rhs.today, overdue: lhs.overdue + rhs.overdue,
                   unscheduled: lhs.unscheduled + rhs.unscheduled, upcoming: lhs.upcoming + rhs.upcoming,
                   completed: lhs.completed + rhs.completed)
        }
    }

    // MARK: 純日期／數量

    /// 可以排新字的日子：今天到考試前一天（含），每個都是那天的開始。考試日已到或已過就是空的
    static func availableDays(now: Date, examDate: Date?, calendar: Calendar = .current) -> [Date] {
        guard let examDate else { return [] }
        let today = calendar.startOfDay(for: now)
        let exam = calendar.startOfDay(for: examDate)
        var days: [Date] = []
        var day = today
        while day < exam {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return days
    }

    /// 每天分幾個：前 remainder 天各多一個。沒有日子就是空的（不做除法）
    static func quotas(count: Int, days: Int) -> [Int] {
        guard count > 0, days > 0 else { return Array(repeating: 0, count: max(days, 0)) }
        let base = count / days
        let remainder = count % days
        return (0..<days).map { $0 < remainder ? base + 1 : base }
    }

    /// N 個字依序分到這些日子，回傳每個字的日期（順序跟輸入一樣）。沒有日子就全部 nil
    static func distribute(count: Int, over days: [Date]) -> [Date?] {
        guard !days.isEmpty else { return Array(repeating: nil, count: count) }
        var result: [Date?] = []
        result.reserveCapacity(count)
        for (day, quota) in zip(days, quotas(count: count, days: days.count)) {
            result.append(contentsOf: Array(repeating: day, count: quota))
        }
        return result
    }

    static func section(scheduled: Date?, completedAt: Date?, now: Date, calendar: Calendar = .current) -> Section {
        if completedAt != nil { return .completed }
        guard let scheduled else { return .unscheduled }
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: scheduled)
        if day == today { return .today }
        return day < today ? .overdue : .upcoming
    }

    /// 改考試日（或手動重新安排）前給使用者看的結果
    struct Preview: Equatable {
        /// 會重新安排的未完成字
        var count: Int
        /// 可以排的天數
        var days: Int
        /// 第一天、最後一天
        var firstDay: Date?
        var lastDay: Date?
        /// 每天最少、最多幾個
        var minPerDay: Int
        var maxPerDay: Int
    }

    static func preview(count: Int, now: Date, examDate: Date?, calendar: Calendar = .current) -> Preview {
        let days = availableDays(now: now, examDate: examDate, calendar: calendar)
        let perDay = quotas(count: count, days: days.count)
        return Preview(count: count, days: days.count, firstDay: days.first, lastDay: days.last,
                       minPerDay: perDay.min() ?? 0, maxPerDay: perDay.max() ?? 0)
    }

    /// 改考試日（或重新安排）前後，每天各排幾個新字：給使用者先看再確認
    struct Comparison: Equatable {
        struct Day: Equatable, Identifiable {
            var day: Date
            var before: Int
            var after: Int
            var id: Date { day }
        }

        /// 今天以後的每一天（原本有排的、改了以後會排的），照日期
        var days: [Day]
        /// 原本逾期的（排在今天以前）
        var overdueBefore: Int
        /// 原本還沒排的
        var unscheduledBefore: Int
        /// 改了以後沒有日子可以排、留在「尚未安排」的
        var unscheduledAfter: Int
        /// 會重新安排的未完成字
        var count: Int
    }

    /// pending：每個未完成字現在的排定日（nil＝還沒排）
    static func comparison(pending: [Date?], now: Date, examDate: Date?, calendar: Calendar = .current) -> Comparison {
        let today = calendar.startOfDay(for: now)
        var before: [Date: Int] = [:]
        var overdue = 0
        var unscheduled = 0
        for date in pending {
            guard let date else {
                unscheduled += 1
                continue
            }
            let day = calendar.startOfDay(for: date)
            if day < today {
                overdue += 1
            } else {
                before[day, default: 0] += 1
            }
        }
        let available = availableDays(now: now, examDate: examDate, calendar: calendar)
        var after: [Date: Int] = [:]
        for (day, quota) in zip(available, quotas(count: pending.count, days: available.count)) where quota > 0 {
            after[day] = quota
        }
        let days = Set(before.keys).union(after.keys).sorted().map {
            Comparison.Day(day: $0, before: before[$0] ?? 0, after: after[$0] ?? 0)
        }
        return Comparison(days: days, overdueBefore: overdue, unscheduledBefore: unscheduled,
                          unscheduledAfter: available.isEmpty ? pending.count : 0, count: pending.count)
    }

    /// 清單每天的份量（還沒背的）：逾期合成一格，之後照日期；給清單詳情上方的長條用
    struct DayLoad: Equatable, Identifiable {
        enum Kind: Equatable {
            case overdue
            case day(Date)
            /// 考試日（不排新字）
            case exam(Date)
        }

        var kind: Kind
        var count: Int
        var id: String {
            switch kind {
            case .overdue: "overdue"
            case .day(let date): "day-\(date.timeIntervalSinceReferenceDate)"
            case .exam(let date): "exam-\(date.timeIntervalSinceReferenceDate)"
            }
        }
    }

    static func dayLoads(scheduled: [Date?], now: Date, examDate: Date?, calendar: Calendar = .current) -> [DayLoad] {
        let today = calendar.startOfDay(for: now)
        var overdue = 0
        var byDay: [Date: Int] = [:]
        for date in scheduled.compactMap({ $0 }) {
            let day = calendar.startOfDay(for: date)
            if day < today { overdue += 1 } else { byDay[day, default: 0] += 1 }
        }
        var result: [DayLoad] = []
        if overdue > 0 { result.append(DayLoad(kind: .overdue, count: overdue)) }
        var days = Set(byDay.keys)
        days.formUnion(availableDays(now: now, examDate: examDate, calendar: calendar))
        let exam = examDate.map { calendar.startOfDay(for: $0) }
        for day in days.sorted() where day != exam {
            result.append(DayLoad(kind: .day(day), count: byDay[day] ?? 0))
        }
        if let exam, exam >= today {
            result.append(DayLoad(kind: .exam(exam), count: byDay[exam] ?? 0))
        }
        return result
    }

    // MARK: 清單的連結

    /// 清單裡的字（停用、已刪的卡不算），照清單順序
    @MainActor
    static func items(of deck: Deck) -> [DeckLink] {
        deck.links
            .filter { $0.card.map { !$0.isRetired } ?? false }
            .sorted(by: itemOrder)
    }

    /// 先依排定日、再依清單順序
    static func itemOrder(_ a: DeckLink, _ b: DeckLink) -> Bool {
        switch (a.scheduledDate, b.scheduledDate) {
        case let (x?, y?) where x != y: return x < y
        case (nil, _?): return false
        case (_?, nil): return true
        default: return a.sortIndex < b.sortIndex
        }
    }

    @MainActor
    static func counts(of deck: Deck, now: Date = Date(), calendar: Calendar = .current) -> Counts {
        var counts = Counts()
        guard deck.isExam else { return counts }
        for link in items(of: deck) {
            counts.add(section(scheduled: link.scheduledDate, completedAt: link.assignmentCompletedAt, now: now, calendar: calendar))
        }
        return counts
    }

    @MainActor
    static func items(of deck: Deck, in section: Section, now: Date = Date(), calendar: Calendar = .current) -> [DeckLink] {
        items(of: deck).filter {
            self.section(scheduled: $0.scheduledDate, completedAt: $0.assignmentCompletedAt, now: now, calendar: calendar) == section
        }
    }

    /// 把還沒排、還沒完成的字排進剩下的考前日期（已經排好的不動）。回傳排了幾個
    @discardableResult
    static func assignUnscheduled(_ links: [DeckLink], examDate: Date?, now: Date, calendar: Calendar = .current) -> Int {
        let pending = links
            .filter { $0.scheduledDate == nil && $0.assignmentCompletedAt == nil }
            .sorted { $0.sortIndex < $1.sortIndex }
        let dates = distribute(count: pending.count, over: availableDays(now: now, examDate: examDate, calendar: calendar))
        var assigned = 0
        for (link, date) in zip(pending, dates) {
            guard let date else { continue }
            link.scheduledDate = date
            assigned += 1
        }
        return assigned
    }

    /// 使用者確認「重新安排未完成字」：未完成的（今天、逾期、之後、尚未安排）全部重新平均；已完成的不動。
    /// 沒有可以排的日子時，未完成的字都回到「尚未安排」
    @discardableResult
    static func reschedule(_ links: [DeckLink], examDate: Date?, now: Date, calendar: Calendar = .current) -> Int {
        let pending = links
            .filter { $0.assignmentCompletedAt == nil }
            .sorted { $0.sortIndex < $1.sortIndex }
        let dates = distribute(count: pending.count, over: availableDays(now: now, examDate: examDate, calendar: calendar))
        for (link, date) in zip(pending, dates) {
            link.scheduledDate = date
        }
        return dates.compactMap { $0 }.count
    }
}

// MARK: - 跟 SwiftData 接起來

/// 清單加字、建立、重新安排時呼叫。只在這些「明確的動作」排日期，打開畫面不會重排
@MainActor
enum ExamAssignments {
    /// 清單裡所有連結（直接用 key 前綴查：剛插入還沒存檔時，deck.links 不一定看得到）
    static func links(of deck: Deck, in context: ModelContext) -> [DeckLink] {
        let prefix = deck.id + "|"
        let descriptor = FetchDescriptor<DeckLink>(predicate: #Predicate { $0.key.starts(with: prefix) })
        return ((try? context.fetch(descriptor)) ?? []).filter { $0.deck?.id == deck.id }
    }

    /// 清單「原本的字」（從 Claude 匯入時就建在這份清單裡的卡）沒有連結，補一筆，排定日和完成時間才有地方放。
    /// 不建新卡、不改卡片 ID
    @discardableResult
    static func ensureLinks(for deck: Deck, in context: ModelContext, now: Date = Date()) -> [DeckLink] {
        guard deck.isExam else { return [] }
        let existing = Set(links(of: deck, in: context).compactMap { $0.card?.id })
        var created: [DeckLink] = []
        for card in deck.cards where !card.isRetired && !existing.contains(card.id) {
            created.append(DeckLink.insert(deck: deck, card: card, sortIndex: card.sortIndex, addedAt: now, into: context))
        }
        return created
    }

    /// 字加進清單之後（加字、從 Claude 匯入、字典加進牌組）：補連結，把 since 之後加入、還沒排的字排進剩下的考前日期。
    /// 考試日已到或已過就留在「尚未安排」
    static func didAddItems(to deck: Deck, since: Date, in context: ModelContext, now: Date = Date()) {
        guard deck.isExam else { return }
        let created = Set(ensureLinks(for: deck, in: context, now: now).map(\.key))
        let fresh = links(of: deck, in: context).filter { created.contains($0.key) || $0.addedAt >= since }
        ExamStudyPlanner.assignUnscheduled(fresh, examDate: deck.examDate, now: now)
    }

    /// 剛建立（或剛從自主單字書改成考前清單）：清單裡還沒排的字全部平均排進去
    static func planNewList(_ deck: Deck, in context: ModelContext, now: Date = Date()) {
        guard deck.isExam else { return }
        ensureLinks(for: deck, in: context, now: now)
        ExamStudyPlanner.assignUnscheduled(links(of: deck, in: context), examDate: deck.examDate, now: now)
    }

    /// 使用者確認後：未完成的字依（新的）考試日重新平均
    static func reschedule(_ deck: Deck, in context: ModelContext, now: Date = Date()) {
        guard deck.isExam else { return }
        ensureLinks(for: deck, in: context, now: now)
        let active = links(of: deck, in: context).filter { $0.card.map { !$0.isRetired } ?? false }
        ExamStudyPlanner.reschedule(active, examDate: deck.examDate, now: now)
    }

    /// 重新安排前的預覽（未完成幾個字、排到幾天）
    static func reschedulePreview(_ deck: Deck, examDate: Date?, now: Date = Date()) -> ExamStudyPlanner.Preview {
        let remaining = ExamStudyPlanner.counts(of: deck, now: now).remaining + deck.cards.filter { card in
            !card.isRetired && !deck.links.contains { $0.card?.id == card.id }
        }.count
        return ExamStudyPlanner.preview(count: remaining, now: now, examDate: examDate)
    }

    /// 把選好的卡加進清單（只建連結，不複製卡片）；回傳加了幾個
    @discardableResult
    static func add(_ cards: [Card], to deck: Deck, in context: ModelContext, now: Date = Date()) -> Int {
        // 順序自己往下數：剛插入的連結 deck.links 不一定馬上看得到
        var present = Set(links(of: deck, in: context).compactMap { $0.card?.id })
        present.formUnion(deck.cards.map(\.id))
        var sortIndex = max(deck.nextSortIndex, (links(of: deck, in: context).map(\.sortIndex).max() ?? -1) + 1)
        var added = 0
        for card in cards where present.insert(card.id).inserted {
            DeckLink.insert(deck: deck, card: card, sortIndex: sortIndex, addedAt: now, into: context)
            sortIndex += 1
            added += 1
        }
        if added > 0 { deck.lastImportedAt = now }
        didAddItems(to: deck, since: now, in: context, now: now)
        return added
    }
}
