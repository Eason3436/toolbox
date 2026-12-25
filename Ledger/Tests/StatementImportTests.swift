import XCTest
@testable import Ledger

final class StatementImportTests: XCTestCase {
    private let bank = AccountInfo(id: UUID(), name: "台新", cardLast4: "1234", currency: "TWD", kind: .debit)
    private let wallet = AccountInfo(id: UUID(), name: "LINE Pay", cardLast4: "", currency: "TWD", kind: .ewallet)
    private let credit = AccountInfo(id: UUID(), name: "國泰信用卡", cardLast4: "9876", currency: "TWD", kind: .credit)
    private let food = CategoryInfo(id: UUID(), name: "餐飲", parentName: nil, isIncome: false)
    private let other = CategoryInfo(id: UUID(), name: "其他", parentName: nil, isIncome: false)
    private let salary = CategoryInfo(id: UUID(), name: "薪水", parentName: nil, isIncome: true)

    private func planner(existing: [ExistingEntry] = [], accounts: [AccountInfo]? = nil) -> ImportPlanner {
        ImportPlanner(accounts: accounts ?? [bank, wallet, credit], categories: [food, other, salary],
                      existing: existing, defaultAccountID: bank.id)
    }

    private func plan(_ csv: String, existing: [ExistingEntry] = [], accounts: [AccountInfo]? = nil,
                      fileName: String = "") throws -> ImportPlanner.Plan {
        planner(existing: existing, accounts: accounts)
            .plan(try StatementParser.records(from: CSVTable.rows(from: csv)), fileName: fileName)
    }

    private func day(_ text: String) throws -> Date { try XCTUnwrap(StatementValue.date(text)).date }

    // MARK: 讀檔

    func testCSVQuotesNewlinesAndDelimiters() {
        XCTAssertEqual(CSVTable.rows(from: "\u{FEFF}a,b\r\n\"x, \"\"y\"\"\",\"1\n2\"\r\n\r\n"), [["a", "b"], ["x, \"y\"", "1\n2"]])
        XCTAssertEqual(CSVTable.rows(from: "a\tb\n1,000\t2"), [["a", "b"], ["1,000", "2"]])
        XCTAssertEqual(CSVTable.rows(from: "a;b\n1;2"), [["a", "b"], ["1", "2"]])
        XCTAssertEqual(CSVTable.rows(from: "a,b\n1,"), [["a", "b"], ["1", ""]])
    }

    func testDates() throws {
        let expected = try day("2026/11/6")
        for text in ["2026-11-06", "115/11/06", "20261106", "1151106", "2026年11月6日", "２０２６/１１/０６"] {
            XCTAssertEqual(StatementValue.date(text)?.date, expected, text)
            XCTAssertEqual(StatementValue.date(text)?.hasTime, false, text)
        }
        XCTAssertEqual(StatementValue.date("2026/11/6 08:05")?.hasTime, true)
        for text in ["", "11/06", "2026/02/30", "2026/13/01", "合計"] { XCTAssertNil(StatementValue.date(text), text) }
    }

    func testAmounts() {
        let cases: [(String, Double?)] = [("1,280", 1280), ("NT$1,280", 1280), ("-45", -45), ("(45)", -45), ("+300", 300),
                                          ("1,280.50 元", 1280.5), ("TWD 86", 86), ("", nil), ("-", nil), ("ABC", nil)]
        for (text, value) in cases { XCTAssertEqual(StatementValue.amount(text), value, text) }
    }

    /// App 自己匯出的格式（Backup.exportCSV）
    func testOwnExportFormat() throws {
        let csv = """
        日期,類型,名稱,金額,分類,子分類,帳戶,轉入帳戶,備註
        2026-11-06 12:30,支出,"麥當勞, 站前店",-150.0,餐飲,,台新,,午餐
        2026-11-05 09:00,收入,十一月薪水,30000.0,薪水,,台新,,
        2026-11-04 10:00,轉帳,轉帳到 LINE Pay,500.0,,,台新,LINE Pay,
        """
        let rows = try plan(csv).rows
        XCTAssertEqual(rows.map(\.kind), [.expense, .income, .transfer])
        XCTAssertEqual(rows.map(\.status), [.ready, .ready, .ready])
        XCTAssertEqual(rows[0].title, "麥當勞, 站前店")
        XCTAssertEqual(rows[0].categoryID, food.id)
        XCTAssertEqual(rows[1].categoryID, salary.id)
        XCTAssertEqual(rows[2].toAccountID, wallet.id)
        XCTAssertTrue(rows.allSatisfy(\.isIncluded))
    }

    func testBankStatementWithPreambleAndTwoAmountColumns() throws {
        let csv = """
        帳號,***1234
        查詢期間,2026/11/01-2026/11/30
        交易日期,摘要,提款(元),存款(元),餘額,備註
        115/11/06,ATM提款,"1,000",,5000,
        115/11/07,利息,,12,5012,
        合計,,1000,12,,
        """
        let rows = try plan(csv, fileName: "交易明細 1234.csv").rows
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.map(\.kind), [.income, .expense])
        XCTAssertEqual(rows.map(\.amount), [12, 1000])
        XCTAssertTrue(rows.allSatisfy { $0.accountID == bank.id })
    }

    func testDirectionRules() throws {
        let card = try plan("消費日期,商店名稱,消費金額\n2026/11/6,誠品,320\n2026/11/7,誠品退貨,-100").rows
        XCTAssertEqual(card.map(\.kind), [.income, .expense])
        let signed = try plan("日期,名稱,金額\n2026/11/6,早餐,-60\n2026/11/7,紅包,500").rows
        XCTAssertEqual(signed.map(\.kind), [.income, .expense])
        // 沒有任何線索：不猜，請使用者確認，而且預設不匯入
        let unclear = try plan("日期,名稱,金額\n2026/11/6,早餐,60").rows
        XCTAssertEqual(unclear[0].issues, [.unclearDirection])
        XCTAssertFalse(unclear[0].isIncluded)
    }

    func testRejectsFilesWithoutHeader() {
        XCTAssertThrowsError(try StatementParser.records(from: CSVTable.rows(from: "hello\nworld"))) {
            XCTAssertEqual($0 as? StatementParser.ParseError, .noHeader)
        }
        XCTAssertThrowsError(try StatementParser.records(from: [["日期", "金額"]])) {
            XCTAssertEqual($0 as? StatementParser.ParseError, .empty)
        }
    }

    // MARK: 重複

    func testDuplicateConsumesExistingEntryOnce() throws {
        let existing = [ExistingEntry(id: UUID(), title: "全家", amount: 45, kind: .expense, date: try day("2026/11/6 08:00"), accountID: bank.id)]
        let csv = "日期,類型,名稱,金額\n2026/11/6 08:00,支出,全家便利商店,45\n2026/11/6 18:00,支出,全家便利商店,45"
        let rows = try plan(csv, existing: existing).rows
        XCTAssertEqual(rows.filter { $0.status == .duplicate }.count, 1)
        XCTAssertEqual(rows.filter(\.isIncluded).count, 1)
    }

    func testReimportingTheSameFileAddsNothing() throws {
        let csv = "日期,類型,名稱,金額\n2026/11/6,支出,全家,45\n2026/11/6,支出,誠品,320\n2026/11/7,收入,利息,12"
        let first = try plan(csv).rows
        XCTAssertEqual(first.filter(\.isIncluded).count, 3)
        let existing = first.map { ExistingEntry(id: UUID(), title: $0.title, amount: $0.amount ?? 0, kind: $0.kind, date: $0.date ?? .now, accountID: $0.accountID) }
        let second = try plan(csv, existing: existing).rows
        XCTAssertEqual(second.filter { $0.status == .duplicate }.count, 3)
        XCTAssertTrue(second.allSatisfy { !$0.isIncluded })
    }

    func testSimilarAndRepeatedRowsNeedReview() throws {
        let existing = [ExistingEntry(id: UUID(), title: "午餐", amount: 120, kind: .expense, date: try day("2026/11/6"), accountID: bank.id)]
        let similar = try plan("日期,類型,名稱,金額\n2026/11/6,支出,八方雲集,120", existing: existing).rows
        XCTAssertEqual(similar[0].issues, [.similarEntry("午餐")])
        let repeated = try plan("日期,類型,名稱,金額\n2026/11/6,支出,咖啡,60\n2026/11/6,支出,咖啡,60").rows
        XCTAssertEqual(repeated.map(\.status).filter { $0 == .needsReview }.count, 1)
    }

    // MARK: 轉帳

    /// 銀行 → 電子支付：是轉帳，不是支出
    func testWalletTopUpBecomesTransfer() throws {
        let rows = try plan("日期,類型,名稱,金額\n2026/11/6,支出,LINE Pay Money 儲值,1000\n2026/11/6,支出,LINE Pay 全家便利商店,45").rows
        let topUp = try XCTUnwrap(rows.first { $0.amount == 1000 })
        XCTAssertEqual(topUp.kind, .transfer)
        XCTAssertEqual(topUp.accountID, bank.id)
        XCTAssertEqual(topUp.toAccountID, wallet.id)
        XCTAssertEqual(rows.first { $0.amount == 45 }?.kind, .expense, "用 LINE Pay 消費不是儲值")
    }

    func testTopUpWithoutWalletAccountIsHeldBack() throws {
        let rows = try plan("日期,類型,名稱,金額\n2026/11/6,支出,街口儲值,1000").rows
        XCTAssertEqual(rows[0].status, .needsReview)
        XCTAssertFalse(rows[0].isIncluded)
    }

    func testBothSidesInOneFileMergeIntoOneTransfer() throws {
        let csv = """
        日期,類型,名稱,金額,帳戶
        2026/11/6 10:00,支出,轉出,500,台新
        2026/11/6 10:01,收入,帳戶轉入,500,LINE Pay
        2026/11/6 12:00,支出,午餐,500,LINE Pay
        """
        let result = try plan(csv)
        XCTAssertEqual(result.mergedTransfers, 1)
        XCTAssertEqual(result.rows.count, 2)
        let transfer = try XCTUnwrap(result.rows.first { $0.kind == .transfer })
        XCTAssertEqual(transfer.accountID, bank.id)
        XCTAssertEqual(transfer.toAccountID, wallet.id)
        let spent = result.rows.filter { $0.kind == .expense }.compactMap(\.amount).reduce(0, +)
        XCTAssertEqual(spent, 500, "同一筆錢只能算一次支出")
    }

    /// 銀行帳單先匯入（已記成轉帳），再匯入電子支付的帳單
    func testOtherSideOfRecordedTransferIsDuplicate() throws {
        let existing = [ExistingEntry(id: UUID(), title: "轉帳到 LINE Pay", amount: 1000, kind: .transfer,
                                      date: try day("2026/11/6"), accountID: bank.id, toAccountID: wallet.id)]
        let rows = try plan("日期,類型,名稱,金額,帳戶\n2026/11/7,收入,帳戶儲值,1000,LINE Pay\n2026/11/6,支出,晚餐,1000,台新", existing: existing).rows
        XCTAssertEqual(rows.first { $0.title == "帳戶儲值" }?.status, .duplicate)
        XCTAssertEqual(rows.first { $0.title == "晚餐" }?.status, .needsReview, "金額剛好一樣的消費不能當重複丟掉")
    }

    func testCreditCardPaymentBecomesTransfer() throws {
        let rows = try plan("日期,類型,名稱,金額\n2026/11/20,支出,國泰信用卡款,8000").rows
        XCTAssertEqual(rows[0].kind, .transfer)
        XCTAssertEqual(rows[0].toAccountID, credit.id)
    }

    // MARK: 帳戶與幣別

    func testUnknownAccountAndForeignCurrencyNeedReview() throws {
        let rows = try plan("日期,類型,名稱,金額,帳戶,幣別\n2026/11/6,支出,Hotel,120,玉山,USD").rows
        XCTAssertEqual(Set(rows[0].issues), [.unknownAccount("玉山"), .foreignCurrency("USD")])
    }

    func testReviewedRowIsIncludedOnceComplete() throws {
        var row = try plan("日期,名稱,金額\n,早餐,-60\n2026/11/7,午餐,-90").rows[0]
        XCTAssertTrue(row.issues.contains(.missingDate))
        row.markReviewed()
        XCTAssertFalse(row.isIncluded)
        row.date = .now
        row.markReviewed()
        XCTAssertTrue(row.isIncluded)
        XCTAssertEqual(row.status, .ready)
    }
}
