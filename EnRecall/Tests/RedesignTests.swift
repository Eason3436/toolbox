import Testing
import Foundation
@testable import EnRecall

/// 0.28.0 改版用到的純邏輯：改考試日前後的每日份量、清單每天的份量、情境回想挖空
@MainActor
struct RedesignTests {
    private let calendar = Calendar.current

    /// 2026-12-03 10:00（本機時間）
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 10)) ?? Date()
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) ?? now
    }

    // MARK: 改考試日預覽

    @Test func comparisonMovesEverythingToNewDays() {
        // 原本：逾期 3（昨天）、今天 8、明天 7；考試日從後天改成 5 天後
        let pending: [Date?] = Array(repeating: day(-1), count: 3) + Array(repeating: day(0), count: 8) + Array(repeating: day(1), count: 7)
        let result = ExamStudyPlanner.comparison(pending: pending, now: now, examDate: day(5))
        #expect(result.count == 18)
        #expect(result.overdueBefore == 3)
        #expect(result.unscheduledAfter == 0)
        // 18 個分到 5 天：4、4、4、3、3
        #expect(result.days.map(\.after) == [4, 4, 4, 3, 3])
        #expect(result.days.map(\.before) == [8, 7, 0, 0, 0])
        #expect(result.days.first?.day == day(0))
        #expect(result.days.last?.day == day(4))
    }

    @Test func comparisonWithoutDaysLeavesWordsUnscheduled() {
        let pending: [Date?] = [day(0), day(0), nil]
        let result = ExamStudyPlanner.comparison(pending: pending, now: now, examDate: day(0))
        #expect(result.unscheduledBefore == 1)
        #expect(result.unscheduledAfter == 3)
        #expect(result.days.map(\.after) == [0])
        #expect(result.days.map(\.before) == [2])
    }

    // MARK: 每天的份量

    @Test func dayLoadsGroupOverdueAndMarkExamDay() {
        let scheduled: [Date?] = [day(-2), day(-1), day(0), day(0), day(1), nil]
        let loads = ExamStudyPlanner.dayLoads(scheduled: scheduled, now: now, examDate: day(3))
        #expect(loads.first == .init(kind: .overdue, count: 2))
        #expect(loads.dropFirst().map(\.count) == [2, 1, 0, 0])
        #expect(loads.last?.kind == .exam(day(3)))
    }

    @Test func dayLoadsWithoutOverdue() {
        let loads = ExamStudyPlanner.dayLoads(scheduled: [day(0)], now: now, examDate: day(1))
        #expect(loads.map(\.kind) == [.day(day(0)), .exam(day(1))])
    }

    // MARK: 情境回想

    @Test func clozeBlanksInflectedForm() {
        let cloze = Cloze.make(sentence: "She studied hard for the test.", zh: "她為考試用功讀書。",
                               highlighter: Highlighter(word: "study"))
        #expect(cloze?.answer == "studied")
        #expect(cloze?.before == "She ")
        #expect(cloze?.after == " hard for the test.")
        #expect(cloze?.zh == "她為考試用功讀書。")
    }

    @Test func clozeMissingWordIsNil() {
        #expect(Cloze.make(sentence: "Nothing to see here.", zh: nil, highlighter: Highlighter(word: "reluctant")) == nil)
    }

    @Test func clozeHintKeepsSpaces() {
        let cloze = Cloze(before: "", answer: "take on", after: "", zh: nil)
        #expect(cloze.letterCount == 6)
        #expect(cloze.hint(0) == "____ __")
        #expect(cloze.hint(2) == "ta__ __")
        #expect(cloze.hint(5) == "take o_")
    }
}
