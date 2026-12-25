import XCTest
@testable import Ledger

final class DocumentProcessingStateTests: XCTestCase {
    func testLateResultCannotReviveCancelledWork() {
        XCTAssertFalse(DocumentProcessingState.cancelled.canMove(to: .reviewing))
        XCTAssertFalse(DocumentProcessingState.cancelled.canMove(to: .saving))
        XCTAssertFalse(DocumentProcessingState.failed.canMove(to: .reviewing))
    }

    func testSavingOnlyStartsFromReview() {
        let all: [DocumentProcessingState] = [.idle, .preparing, .scanning, .extracting, .reviewing, .saving, .completed, .failed, .cancelled]
        XCTAssertEqual(all.filter { $0.canMove(to: .saving) }, [.reviewing])
        XCTAssertEqual(all.filter(\.isProcessing), [.preparing, .scanning, .extracting])
        XCTAssertTrue(all.filter(\.isProcessing).allSatisfy { $0.canMove(to: .cancelled) && $0.canMove(to: .failed) })
    }
}
