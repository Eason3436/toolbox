import Foundation
import SwiftData

extension AccountInfo {
    init(_ account: Account) {
        self.init(id: account.id, name: account.name, cardLast4: account.cardLast4, currency: account.currency, kind: account.kind)
    }
}

extension ImportPlanner {
    /// 用目前帳本的帳戶、分類、交易規劃一份帳單。讀帳本在主執行緒，比對在背景
    @MainActor
    static func batch(_ records: [StatementRecord], fileName: String) async throws -> ImportBatch {
        let entries = (try? Store.context.fetch(FetchDescriptor<Entry>())) ?? []
        let existing = entries.map {
            ExistingEntry(id: $0.id, title: $0.title, amount: $0.amount, kind: $0.kind, date: $0.date,
                          accountID: $0.account?.id, toAccountID: $0.toAccount?.id)
        }
        let learned = try await learnedCategories(for: records)
        let accounts = Store.accounts().map(AccountInfo.init)
        let categories = Store.categories().map { CategoryInfo(id: $0.id, name: $0.name, parentName: $0.parent?.name, isIncome: $0.isIncome) }
        let defaultAccount = (Store.account(id: Prefs.defaultAccountID) ?? Store.accounts().first)?.id

        let plan = await Task.detached(priority: .userInitiated) {
            ImportPlanner(accounts: accounts, categories: categories, existing: existing, defaultAccountID: defaultAccount,
                          learnedCategory: { title, isIncome in learned[isIncome]?[title] },
                          titleKey: { BrandLogo.groupKey(for: $0) })
                .plan(records, fileName: fileName)
        }.value
        try Task.checkCancellation()
        return ImportBatch(origin: .statement, fileName: fileName, rows: plan.rows, mergedTransfers: plan.mergedTransfers)
    }

    /// 每個商家過去用的分類（跟手動記帳用同一套 `Learned`）；同名只查一次，分段讓出主執行緒
    @MainActor
    private static func learnedCategories(for records: [StatementRecord]) async throws -> [Bool: [String: UUID]] {
        var result: [Bool: [String: UUID]] = [:]
        let titles = Set(records.map(\.title))
        for isIncome in [false, true] {
            let pool = Store.categories(income: isIncome)
            for (index, title) in titles.enumerated() {
                if let id = Learned.category(for: title, in: pool)?.id { result[isIncome, default: [:]][title] = id }
                if index % 20 == 19 {
                    await Task.yield()
                    try Task.checkCancellation()
                }
            }
        }
        return result
    }
}
