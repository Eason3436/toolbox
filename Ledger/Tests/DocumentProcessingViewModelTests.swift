import XCTest
@testable import Ledger

@MainActor
final class DocumentProcessingViewModelTests: XCTestCase {
    private struct Failure: LocalizedError { var errorDescription: String? { "測試用的失敗" } }

    private let photo = DocumentSource.photo(Data())
    private let draft = EntryDraft(amount: 86, merchant: "示範書店", date: nil)

    private func wait(until condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), "等不到預期的狀態", file: file, line: line)
    }

    func testReportsRealStagesThenReview() async {
        var stages: [DocumentProcessingState] = []
        let model = DocumentProcessingViewModel { _, report in
            report(.scanning)
            report(.extracting)
            return .entry(EntryDraft(amount: 86, merchant: "", date: nil))
        }
        XCTAssertEqual(model.state, .idle)
        model.start(photo)
        stages.append(model.state)
        await wait { model.state == .reviewing }
        XCTAssertEqual(stages, [.preparing])
        XCTAssertTrue(model.motion.isFinishing, "結果回來後動畫要收尾")
        XCTAssertNotNil(model.outcome)
    }

    /// 取消後，辨識晚一步才回來：結果不採用，也不能寫入
    func testLateResultAfterCancelIsIgnored() async throws {
        var release: CheckedContinuation<Void, Never>?
        var returned = false
        let draft = draft
        let model = DocumentProcessingViewModel { _, report in
            report(.scanning)
            await withCheckedContinuation { release = $0 }
            returned = true
            return .entry(draft)
        }
        model.start(photo)
        await wait { release != nil }
        model.cancel()
        XCTAssertEqual(model.state, .cancelled)
        release?.resume()
        await wait { returned }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.state, .cancelled)
        XCTAssertNil(model.outcome)
        var writes = 0
        XCTAssertNil(model.save { writes += 1 })
        XCTAssertEqual(writes, 0)
    }

    func testStartingTwiceRunsOnce() async {
        var runs = 0
        let draft = draft
        let model = DocumentProcessingViewModel { _, _ in
            runs += 1
            return .entry(draft)
        }
        model.start(photo)
        model.start(photo)
        await wait { model.state == .reviewing }
        XCTAssertEqual(runs, 1)
    }

    func testSavesOnlyOnce() async {
        let draft = draft
        let model = DocumentProcessingViewModel { _, _ in .entry(draft) }
        model.start(photo)
        await wait { model.state == .reviewing }
        var writes = 0
        XCTAssertNotNil(model.save { writes += 1 })
        XCTAssertNil(model.save { writes += 1 })
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(model.state, .completed)
    }

    func testFailedSaveCanBeRetried() async {
        let draft = draft
        let model = DocumentProcessingViewModel { _, _ in .entry(draft) }
        model.start(photo)
        await wait { model.state == .reviewing }
        XCTAssertNil(model.save { throw Failure() } as Void?)
        XCTAssertEqual(model.state, .reviewing)
        XCTAssertNotNil(model.errorText)
        XCTAssertNotNil(model.save {})
    }

    func testFailureThenRetry() async {
        var attempts = 0
        let draft = draft
        let model = DocumentProcessingViewModel { _, _ in
            attempts += 1
            if attempts == 1 { throw Failure() }
            return .entry(draft)
        }
        model.start(photo)
        await wait { model.state == .failed }
        XCTAssertEqual(model.errorText, "測試用的失敗")
        XCTAssertTrue(model.motion.isFinishing)
        model.retry()
        XCTAssertFalse(model.motion.isFinishing, "重試要重新掃描")
        await wait { model.state == .reviewing }
        XCTAssertNil(model.errorText)
    }

    func testUnsupportedFilesSaySoInsteadOfPretending() async throws {
        for (name, kind) in [("a.xlsx", DocumentSource.Kind.spreadsheet), ("a.pdf", .pdf), ("a.zip", .unknown)] {
            XCTAssertEqual(DocumentSource.Kind.detect(URL(filePath: "/tmp/\(name)")), kind)
            XCTAssertFalse(kind.isSupported)
        }
        let file = URL.temporaryDirectory.appending(path: "statement-\(UUID().uuidString).pdf")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = DocumentProcessingViewModel()
        model.start(try DocumentSource.importing(file))
        await wait { model.state == .failed }
        XCTAssertEqual(model.errorText, DocumentSource.Kind.pdf.unsupportedMessage)
        model.close()
    }

    func testTemporaryCopyIsRemovedOnClose() async throws {
        let file = URL.temporaryDirectory.appending(path: "x-\(UUID().uuidString).csv")
        try Data("日期,名稱,金額\n2026/11/6,早餐,-60".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let source = try DocumentSource.importing(file)
        guard case .file(let copy) = source.content else { return XCTFail("應該是檔案") }
        let model = DocumentProcessingViewModel()
        model.start(source)
        await wait { model.state == .reviewing }
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        await wait { model.thumbnail != nil }
        model.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "原檔不能動")
    }
}
