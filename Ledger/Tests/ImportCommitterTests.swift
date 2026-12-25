import SwiftData
import XCTest
@testable import Ledger

/// 全部用記憶體裡的資料庫，不碰 App 的帳本
@MainActor
final class ImportCommitterTests: XCTestCase {
    private var container: ModelContainer?

    private func makeContext() throws -> ModelContext {
        let schema = Schema([Account.self, Category.self, Entry.self, Bill.self, Asset.self, AssetLot.self, Budget.self, Goal.self, Loan.self])
        let made = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        container = made
        return made.mainContext
    }

    private func entries(_ context: ModelContext) throws -> [Entry] {
        try context.fetch(FetchDescriptor<Entry>(sortBy: [SortDescriptor(\.amount)]))
    }

    func testWritesOnlyIncludedRows() throws {
        let context = try makeContext()
        let bank = Account(name: "銀行"), wallet = Account(name: "電子支付", kind: .ewallet)
        context.insert(bank)
        context.insert(wallet)
        var lunch = ImportRow(date: .now, title: "午餐", amount: 120, kind: .expense)
        lunch.accountID = bank.id
        lunch.isIncluded = true
        var topUp = ImportRow(date: .now, title: "儲值", amount: 1000, kind: .transfer)
        topUp.accountID = bank.id
        topUp.toAccountID = wallet.id
        topUp.isIncluded = true
        let skipped = ImportRow(date: .now, title: "重複", amount: 45, kind: .expense)
        var incomplete = ImportRow(date: nil, title: "沒日期", amount: 45, kind: .expense)
        incomplete.isIncluded = true

        let batch = ImportBatch(origin: .statement, fileName: "", rows: [lunch, topUp, skipped, incomplete])
        XCTAssertEqual(try ImportCommitter.commit(batch, context: context).entries, 2)
        let saved = try entries(context)
        XCTAssertEqual(saved.map(\.title), ["午餐", "儲值"])
        // 轉帳移動餘額，但不算支出
        XCTAssertEqual(saved.reduce(0) { $0 + $1.signedAmount }, -120)
        XCTAssertEqual(bank.balance, -1120)
        XCTAssertEqual(wallet.balance, 1000)
    }

    func testLedgerBackupPreviewSkipsExistingAndRestoresOnce() throws {
        let context = try makeContext()
        let kept = Entry(title: "已經有的", amount: 10, kind: .expense)
        context.insert(kept)
        try context.save()

        var file = Backup.File()
        let accountID = UUID(), newID = UUID()
        file.accounts = [.init(id: accountID, name: "備份帳戶", kind: "debit", currency: "TWD", color: "#2C2C2E", initial: 0, last4: "", order: 0, archived: false)]
        func dto(_ id: UUID, _ title: String, _ amount: Double) -> Backup.EntryDTO {
            .init(id: id, title: title, amount: amount, kind: "expense", date: .now, note: "", source: "manual", raw: nil, billKey: nil,
                  exclude: false, category: nil, account: accountID, toAccount: nil, bill: nil, goal: nil)
        }
        let unwanted = UUID()
        file.entries = [dto(kept.id, "已經有的", 10), dto(newID, "新的", 20), dto(unwanted, "不要的", 30)]

        var batch = Backup.preview(file, fileName: "", context: context)
        XCTAssertEqual(batch.count(.duplicate), 1)
        XCTAssertEqual(batch.includedCount, 2)
        XCTAssertEqual(batch.extras, ["1 個帳戶"])
        XCTAssertEqual(try entries(context).count, 1, "預覽不能寫入")

        let index = try XCTUnwrap(batch.rows.firstIndex { $0.id == unwanted })
        batch.rows[index].isIncluded = false
        _ = try ImportCommitter.commit(batch, context: context)
        XCTAssertEqual(try entries(context).map(\.title), ["已經有的", "新的"])

        let again = Backup.preview(file, fileName: "", context: context)
        XCTAssertEqual(again.count(.duplicate), 2)
        XCTAssertEqual(again.extras, [])
    }

    /// 整段：App 匯出的 CSV 格式 → 預覽 → 寫入 → 再匯入一次什麼都不加
    func testStatementRoundTrip() throws {
        let context = try makeContext()
        let bank = Account(name: "銀行")
        context.insert(bank)
        let csv = "日期,類型,名稱,金額,帳戶\n2026/11/6,支出,全家,45,銀行\n2026/11/7,收入,利息,12,銀行"
        func batch() throws -> ImportBatch {
            let existing = try entries(context).map {
                ExistingEntry(id: $0.id, title: $0.title, amount: $0.amount, kind: $0.kind, date: $0.date, accountID: $0.account?.id)
            }
            let planner = ImportPlanner(accounts: [AccountInfo(bank)], categories: [], existing: existing, defaultAccountID: nil,
                                        titleKey: { BrandLogo.groupKey(for: $0) })
            return ImportBatch(origin: .statement, fileName: "", rows: planner.plan(try StatementParser.records(from: CSVTable.rows(from: csv))).rows)
        }
        XCTAssertEqual(try ImportCommitter.commit(batch(), context: context).entries, 2)
        XCTAssertEqual(try ImportCommitter.commit(batch(), context: context).entries, 0)
        XCTAssertEqual(try entries(context).count, 2)
    }
}
