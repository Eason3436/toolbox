import XCTest
@testable import Ledger

/// 照片 → 草稿：分類成發票或付款截圖、欄位位置、實際 OCR
@MainActor
final class DocumentRecognitionTests: XCTestCase {
    private typealias Observation = ReceiptLayoutParser.Observation

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "png")))
    }

    func testClassifiesReceiptsAndPayments() {
        func kind(_ text: String) -> PhotoTextKind { .classify(text, layout: ReceiptLayoutParser.parse([])) }
        XCTAssertEqual(kind("付款成功 NT$ 185 示範咖啡"), .payment)
        XCTAssertEqual(kind("LINE Pay 交易完成"), .payment)
        XCTAssertEqual(kind("電子發票證明聯 信用卡刷卡"), .receipt, "發票上也會寫付款方式")
        XCTAssertEqual(kind("看不出來"), .receipt)
    }

    func testLocatesTotalNotTheSameNumberInItems() throws {
        let observations = [
            Observation(text: "示範書店", minX: 0.3, minY: 0.85, width: 0.4, height: 0.04),
            Observation(text: "2026/11/30 14:06", minX: 0.1, minY: 0.75, width: 0.4, height: 0.02),
            Observation(text: "小說 x1 350", minX: 0.1, minY: 0.5, width: 0.8, height: 0.02),
            Observation(text: "合計 350", minX: 0.6, minY: 0.2, width: 0.3, height: 0.02),
        ]
        let regions = DocumentFieldLocator.regions(amount: 350, merchant: "示範書店", dateText: "2026/11/30", in: observations)
        XCTAssertEqual(try XCTUnwrap(regions[.amount]).midY, 0.79, accuracy: 0.001)
        XCTAssertGreaterThan(try XCTUnwrap(regions[.amount]).minX, 0.7)
        XCTAssertEqual(try XCTUnwrap(regions[.merchant]).midY, 0.13, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(regions[.date]).midY, 0.24, accuracy: 0.001)
        XCTAssertTrue(DocumentFieldLocator.regions(amount: 999, merchant: "別家", dateText: "", in: observations).isEmpty, "對不上就不給位置")
    }

    func testReadsReceiptPhoto() async throws {
        let draft = try await DocumentParser.parsePhoto(fixture("receipt")) { _ in }
        XCTAssertNotNil(draft.receipt)
        XCTAssertEqual(draft.amount, 520)
        XCTAssertEqual(draft.date.map { Calendar.current.component(.day, from: $0) }, 30)
        XCTAssertNotNil(draft.regions[.amount])
    }

    func testReadsPaymentScreenshot() async throws {
        let draft = try await DocumentParser.parsePhoto(fixture("payment")) { _ in }
        XCTAssertNil(draft.receipt)
        XCTAssertEqual(draft.amount, 185)
        XCTAssertFalse(draft.isIncome)
        XCTAssertEqual(draft.payMethod, "LINE Pay")
        XCTAssertNil(draft.notice, "用 LINE Pay 消費不是儲值")
    }

    func testDecodesBig5Statement() throws {
        let text = try String(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "statement", withExtension: "csv")), encoding: .utf8)
        // 台灣銀行的 CSV 常是 Big5；repo 裡存 UTF-8，這裡再轉
        let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosChineseTrad.rawValue)))
        let data = try XCTUnwrap(text.data(using: big5))
        XCTAssertNil(String(data: data, encoding: .utf8))
        let records = try StatementParser.records(from: CSVTable.rows(from: XCTUnwrap(DocumentParser.decodeText(data))))
        XCTAssertEqual(records.count, 7)
        XCTAssertEqual(records.first?.title, "示範書店")
        XCTAssertEqual(records.filter { $0.kind == .income }.count, 1)
    }

    func testAccountMatcherKeepsShortcutRules() {
        let a = AccountInfo(id: UUID(), name: "台新", cardLast4: "1234", currency: "TWD", kind: .debit)
        let b = AccountInfo(id: UUID(), name: "台新 Richart", cardLast4: "", currency: "TWD", kind: .debit)
        XCTAssertEqual(AccountMatcher.match(name: "台新", in: [b, a]), a)
        XCTAssertEqual(AccountMatcher.match(last4: "1234", in: [b, a]), a)
        XCTAssertEqual(AccountMatcher.match(text: "台新Richart 消費 100 元", in: [a, b]), b)
        XCTAssertNil(AccountMatcher.match(last4: "", text: "", in: [a, b]))
    }
}
