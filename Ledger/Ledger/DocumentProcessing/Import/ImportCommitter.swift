import Foundation
import SwiftData

/// 把確認過的預覽寫進帳本。全部成功才算數，中途失敗就整批還原
@MainActor
enum ImportCommitter {
    struct Summary: Equatable {
        var entries: Int
        /// 交易以外的說明（備份檔的帳戶、分類等）
        var detail = ""
    }

    static func commit(_ batch: ImportBatch, context other: ModelContext? = nil) throws -> Summary {
        let context = other ?? Store.context
        // 先存好其他還沒存的修改，還原時才不會連它們一起丟掉
        try context.save()
        do {
            let included = batch.rows.filter { $0.isIncluded && $0.isComplete }
            switch batch.origin {
            case .statement:
                insert(included, into: context)
                try context.save()
                return Summary(entries: included.count)
            case .ledgerBackup(let file):
                let count = try Backup.restore(Backup.applying(included, to: file), context: context)
                return Summary(entries: included.count, detail: count > included.count ? "另外加入 \(count - included.count) 筆帳戶、分類等資料" : "")
            case .cashew(let url):
                let rows = Dictionary(included.compactMap { row in row.sourceKey.map { ($0, row) } }, uniquingKeysWith: { a, _ in a })
                let report = try CashewImporter.importBackup(at: url, context: context, selection: rows)
                return Summary(entries: report.entries, detail: report.text)
            }
        } catch {
            context.rollback()
            throw error
        }
    }

    private static func insert(_ rows: [ImportRow], into context: ModelContext) {
        let accounts = Dictionary(((try? context.fetch(FetchDescriptor<Account>())) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let categories = Dictionary(((try? context.fetch(FetchDescriptor<Category>())) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for row in rows {
            guard let date = row.date, let amount = row.amount else { continue }
            let entry = Entry(title: row.title, amount: amount, kind: row.kind, date: date,
                              category: row.kind == .transfer ? nil : row.categoryID.flatMap { categories[$0] },
                              account: row.accountID.flatMap { accounts[$0] }, note: row.note)
            if row.kind == .transfer { entry.toAccount = row.toAccountID.flatMap { accounts[$0] } }
            entry.payMethod = PayMethod.detect(in: row.title + " " + row.note)
            context.insert(entry)
        }
    }
}
