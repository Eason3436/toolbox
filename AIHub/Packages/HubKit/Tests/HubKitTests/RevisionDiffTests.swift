import Foundation
import XCTest
@testable import HubKit

final class RevisionDiffTests: XCTestCase {
    func testIdenticalTextHasNoChanges() {
        let diff = RevisionDiff.diff(old: "第一段\n第二段", new: "第一段\n\n第二段\n")
        XCTAssertFalse(diff.hasChanges, "空行不算差異")
        XCTAssertEqual(diff.lines.map(\.change), [.unchanged, .unchanged])
    }

    func testInsertionAndRemoval() {
        let diff = RevisionDiff.diff(old: "A\nB\nC", new: "A\nC\nD")
        XCTAssertEqual(diff.lines.map(\.text), ["A", "B", "C", "D"])
        XCTAssertEqual(diff.lines.map(\.change), [.unchanged, .removed, .unchanged, .inserted])
        XCTAssertEqual(diff.insertedCount, 1)
        XCTAssertEqual(diff.removedCount, 1)
    }

    func testReplacementShowsRemovalBeforeInsertion() {
        let diff = RevisionDiff.diff(old: "A\nB", new: "A\nB2")
        XCTAssertEqual(diff.lines.map(\.change), [.unchanged, .removed, .inserted])
        XCTAssertEqual(diff.lines.map(\.text), ["A", "B", "B2"])
    }

    func testEmptyBase() {
        let diff = RevisionDiff.diff(old: "", new: "A\nB")
        XCTAssertEqual(diff.lines.map(\.change), [.inserted, .inserted])
        let removed = RevisionDiff.diff(old: "A", new: "")
        XCTAssertEqual(removed.lines.map(\.change), [.removed])
    }

    func testLongChineseParagraphSplitsIntoSentences() {
        let base = "第一週讀完第一章並寫下三個問題，第二週讀第二章。週末整理筆記，把重點放進工作區，再交給下一個 AI 接手！最後檢查一次要求有沒有遺漏？"
        let target = "第一週讀完第一章並寫下三個問題，第二週讀第二章。週末整理筆記，把重點放進工作區，再交給下一個 AI 接手！最後請使用者確認。"
        XCTAssertGreaterThan(base.count, RevisionDiff.sentenceSplitThreshold)
        let diff = RevisionDiff.diff(old: base, new: target)
        XCTAssertEqual(diff.lines.filter { $0.change == .unchanged }.count, 2, "相同的句子不標成差異")
        XCTAssertEqual(diff.removedCount, 1)
        XCTAssertEqual(diff.insertedCount, 1)
    }

    func testSentenceSplittingKeepsClosingQuotes() {
        let sentences = RevisionDiff.sentences(of: "他說：「好。」然後離開。版本 3.14 不切開. 結束")
        XCTAssertEqual(sentences, ["他說：「好。」", "然後離開。", "版本 3.14 不切開. 結束"])
    }

    func testSnapshotDiffAcrossFields() throws {
        let base = WorkspaceVersion(revision: 1, actor: "dot", createdAt: nil, snapshot: WorkspaceSnapshot(
            draft: "第一週：讀完第一章。",
            requirements: [.string("每週兩小時")],
            sources: [],
            summary: "初版",
            nextSteps: [.string("排第二週")]
        ))
        let target = WorkspaceVersion(revision: 2, actor: "claude", createdAt: nil, snapshot: WorkspaceSnapshot(
            draft: "第一週：讀完第一章。\n第二週：讀第二章並做筆記。",
            requirements: [.string("每週兩小時"), .object(["text": .string("用繁體中文")])],
            sources: [.string("https://example.com")],
            summary: "補上第二週",
            nextSteps: [.string("確認第三週")]
        ))
        let diff = SnapshotDiff(base: base, target: target)
        XCTAssertEqual(diff.baseRevision, 1)
        XCTAssertEqual(diff.targetRevision, 2)
        XCTAssertEqual(diff.draft.insertedCount, 1)
        XCTAssertEqual(diff.draft.removedCount, 0)
        XCTAssertEqual(diff.requirements.insertedCount, 1)
        XCTAssertEqual(diff.sources.insertedCount, 1)
        XCTAssertEqual(diff.nextSteps.insertedCount, 1)
        XCTAssertEqual(diff.nextSteps.removedCount, 1)
        XCTAssertTrue(diff.summary.hasChanges)
        XCTAssertEqual(diff.totalInserted, 4)
        XCTAssertEqual(diff.totalRemoved, 1)
        XCTAssertTrue(diff.hasChanges)
    }

    func testDiffDoesNotMutateInputs() {
        let old = "A\nB"
        let new = "A\nC"
        _ = RevisionDiff.diff(old: old, new: new)
        XCTAssertEqual(old, "A\nB")
        XCTAssertEqual(new, "A\nC")
    }

    func testLargeInputPerformsReasonably() {
        let old = (0..<2000).map { "第 \($0) 段" }.joined(separator: "\n")
        let new = (0..<2000).map { $0 % 50 == 0 ? "第 \($0) 段（改）" : "第 \($0) 段" }.joined(separator: "\n")
        let start = Date()
        let diff = RevisionDiff.diff(old: old, new: new)
        XCTAssertEqual(diff.insertedCount, 40)
        XCTAssertEqual(diff.removedCount, 40)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}
