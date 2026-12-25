import Foundation

/// 比對重複需要的既有交易資料
struct ExistingEntry: Equatable, Sendable {
    var id: UUID
    var title: String
    var amount: Double
    var kind: EntryKind
    var date: Date
    var accountID: UUID?
    var toAccountID: UUID?
}

struct CategoryInfo: Equatable, Sendable {
    var id: UUID
    var name: String
    var parentName: String?
    var isIncome: Bool
}

/// 帳單列 → 匯入預覽：配對帳戶與分類、認出轉帳、標出重複和要確認的列。
/// 只算不寫；寫入在 `ImportCommitter`。
struct ImportPlanner {
    struct Plan: Equatable, Sendable {
        var rows: [ImportRow]
        /// 檔案裡「轉出＋轉入」兩列合成一筆轉帳的數量
        var mergedTransfers = 0
    }

    var accounts: [AccountInfo]
    var categories: [CategoryInfo]
    var existing: [ExistingEntry]
    /// 帳單沒寫帳戶時用哪一個
    var defaultAccountID: UUID?
    /// 同商家過去用的分類（`Learned.category`）
    var learnedCategory: (_ title: String, _ isIncome: Bool) -> UUID? = { _, _ in nil }
    /// 店名正規化（`BrandLogo.groupKey`）：「全家便利商店」和「FamilyMart」視為同一家
    var titleKey: (String) -> String = { $0 }
    var calendar: Calendar = .current

    func plan(_ records: [StatementRecord], fileName: String = "") -> Plan {
        // 帳單常把帳戶寫在檔名（「台新 1234 交易明細.csv」）
        let fileAccount = AccountMatcher.match(last4: Self.last4(in: fileName), text: fileName, in: accounts)
        var rows: [ImportRow] = []
        var seen: Set<StatementRecord> = []
        for record in records {
            var row = makeRow(record, fileAccount: fileAccount)
            var identity = record
            identity.line = 0
            if !seen.insert(identity).inserted { row.issues.append(.repeatedInFile) }
            rows.append(row)
        }
        let merged = mergeTransferPairs(&rows)
        markDuplicates(&rows)
        for i in rows.indices { rows[i].isIncluded = rows[i].status == .ready && rows[i].isComplete }
        rows.sort { ($0.date ?? .distantFuture) > ($1.date ?? .distantFuture) }
        return Plan(rows: rows, mergedTransfers: merged)
    }

    // MARK: 單列

    private func makeRow(_ record: StatementRecord, fileAccount: AccountInfo?) -> ImportRow {
        var row = ImportRow(date: record.date, title: record.title.isEmpty ? "未命名" : record.title,
                            amount: record.amount, kind: record.kind ?? .expense)
        row.note = record.note == record.title ? "" : record.note
        if record.date == nil { row.issues.append(.missingDate) }
        if (record.amount ?? 0) == 0 { row.issues.append(.missingAmount) }
        if record.kind == nil { row.issues.append(.unclearDirection) }

        let named = record.account.isEmpty ? nil
            : AccountMatcher.match(name: record.account, last4: Self.last4(in: record.account), text: record.account, in: accounts)
        if !record.account.isEmpty, named == nil { row.issues.append(.unknownAccount(record.account)) }
        let account = named ?? fileAccount ?? accounts.first { $0.id == defaultAccountID }
        row.accountID = account?.id
        if !record.currency.isEmpty, let account, !Self.sameCurrency(record.currency, account.currency) {
            row.issues.append(.foreignCurrency(record.currency))
        }

        resolveTransfer(&row, record: record)
        if row.kind != .transfer {
            row.categoryID = category(for: record, title: row.title, income: row.kind == .income)
        }
        return row
    }

    /// 儲值到電子支付、繳信用卡：改成轉帳，不算支出
    private func resolveTransfer(_ row: inout ImportRow, record: StatementRecord) {
        let text = record.title + " " + record.note
        if row.kind == .transfer {
            let target = AccountMatcher.match(name: record.toAccount, text: record.toAccount, in: accounts)
                ?? TransferHints.walletAccount(for: text, in: accounts)
            row.toAccountID = target?.id == row.accountID ? nil : target?.id
            if row.toAccountID == nil { row.issues.append(.possibleTransfer("看不出轉到哪個帳戶")) }
            return
        }
        guard row.kind == .expense else { return }
        if TransferHints.isWalletTopUp(text) {
            if let wallet = TransferHints.walletAccount(for: text, in: accounts), wallet.id != row.accountID {
                row.kind = .transfer
                row.toAccountID = wallet.id
            } else {
                row.issues.append(.possibleTransfer("像是儲值到電子支付，記成支出會跟之後的消費重複"))
            }
        } else if TransferHints.isCardPayment(text) {
            let cards = accounts.filter { $0.kind == .credit && $0.id != row.accountID }
            if let card = cards.first, cards.count == 1 {
                row.kind = .transfer
                row.toAccountID = card.id
            } else {
                row.issues.append(.possibleTransfer("像是繳信用卡費，刷卡時記過就會重複"))
            }
        }
    }

    private func category(for record: StatementRecord, title: String, income: Bool) -> UUID? {
        let pool = categories.filter { $0.isIncome == income }
        if !record.subcategory.isEmpty,
           let hit = pool.first(where: { $0.name == record.subcategory && ($0.parentName ?? record.category) == record.category }) { return hit.id }
        if !record.category.isEmpty, let hit = pool.first(where: { $0.name == record.category }) { return hit.id }
        if let learned = learnedCategory(title, income), pool.contains(where: { $0.id == learned }) { return learned }
        if let direct = pool.filter({ title.contains($0.name) }).max(by: { $0.name.count < $1.name.count }) { return direct.id }
        return pool.first { $0.name == (income ? "其他收入" : "其他") }?.id
    }

    // MARK: 檔案內的轉出＋轉入

    /// 同一份檔案裡 A 帳戶轉出、B 帳戶轉入同金額：合成一筆轉帳
    private func mergeTransferPairs(_ rows: inout [ImportRow]) -> Int {
        var removed: Set<UUID> = []
        for i in rows.indices where rows[i].kind == .expense || rows[i].kind == .transfer {
            guard let from = rows[i].accountID, let amount = rows[i].amount, amount > 0, let date = rows[i].date else { continue }
            let candidates = rows.indices.filter { j in
                guard rows[j].kind == .income, !removed.contains(rows[j].id), let to = rows[j].accountID, to != from,
                      Self.sameAmount(rows[j].amount, amount), let other = rows[j].date else { return false }
                if rows[i].kind == .transfer, let target = rows[i].toAccountID, target != to { return false }
                return abs(other.timeIntervalSince(date)) <= 2 * 86_400
            }
            guard let j = candidates.min(by: { distance(rows[$0], date) < distance(rows[$1], date) }) else { continue }
            // 要付出的那一邊自己寫了轉帳才合併；只有金額剛好一樣時交給使用者看，不能把一筆消費吃掉
            if rows[i].kind == .transfer || TransferHints.mentionsTransfer(rows[i].title + " " + rows[i].note) {
                rows[i].kind = .transfer
                rows[i].toAccountID = rows[j].accountID
                rows[i].categoryID = nil
                rows[i].issues.removeAll { if case .possibleTransfer = $0 { return true } else { return false } }
                removed.insert(rows[j].id)
            } else {
                rows[i].issues.append(.possibleTransfer("另一個帳戶同時收到同樣的金額"))
                rows[j].issues.append(.possibleTransfer("另一個帳戶同時付出同樣的金額"))
            }
        }
        rows.removeAll { removed.contains($0.id) }
        return removed.count
    }

    private func distance(_ row: ImportRow, _ date: Date) -> TimeInterval {
        abs((row.date ?? .distantFuture).timeIntervalSince(date))
    }

    // MARK: 跟帳本比對

    /// 帳本裡的每一筆只抵銷一列：檔案裡同一天買兩次、帳本只記一次時，第二次還是會匯入
    private func markDuplicates(_ rows: inout [ImportRow]) {
        var byAmount: [Int: [ExistingEntry]] = [:]
        for e in existing { byAmount[Self.cents(e.amount), default: []].append(e) }
        var used: Set<UUID> = []

        func pool(_ row: ImportRow) -> [ExistingEntry] {
            guard let amount = row.amount, row.date != nil else { return [] }
            return (byAmount[Self.cents(amount)] ?? []).filter { !used.contains($0.id) }
        }

        // 先找確定的，再找相似的，才不會被前面的列先占走
        for i in rows.indices {
            guard let date = rows[i].date else { continue }
            if let hit = pool(rows[i]).first(where: { isDuplicate(rows[i], of: $0, on: date) }) {
                used.insert(hit.id)
                rows[i].duplicateOf = hit.title
            }
        }
        for i in rows.indices where rows[i].duplicateOf == nil {
            guard let date = rows[i].date else { continue }
            if let hit = pool(rows[i]).first(where: { isSimilar(rows[i], to: $0, on: date) }) {
                used.insert(hit.id)
                rows[i].issues.append(.similarEntry(hit.title))
            } else if let hit = pool(rows[i]).first(where: { isOtherSide(rows[i], of: $0, on: date) }) {
                rows[i].issues.append(.possibleTransfer("帳本裡「\(hit.title)」同時有同樣的金額"))
            }
        }
    }

    private func isDuplicate(_ row: ImportRow, of e: ExistingEntry, on date: Date) -> Bool {
        if e.kind == .transfer {
            // 已經記成轉帳的那筆錢，轉出或轉入任一邊的帳單都算重複
            guard dayDistance(date, e.date) <= 2 else { return false }
            if row.kind == .transfer { return e.accountID == row.accountID && e.toAccountID == row.toAccountID }
            return isLeg(row, of: e) && TransferHints.mentionsTransfer(row.title + " " + row.note)
        }
        return e.kind == row.kind && dayDistance(date, e.date) == 0 && sameTitle(row.title, e.title)
    }

    private func isSimilar(_ row: ImportRow, to e: ExistingEntry, on date: Date) -> Bool {
        guard e.kind == row.kind, e.kind != .transfer else { return false }
        let days = dayDistance(date, e.date)
        // 同一天同金額；或同一家店差幾天（入帳日比消費日晚）
        return days == 0 || (days <= 3 && sameTitle(row.title, e.title))
    }

    /// 這一列是不是那筆轉帳的轉出或轉入
    private func isLeg(_ row: ImportRow, of transfer: ExistingEntry) -> Bool {
        guard let account = row.accountID else { return false }
        return row.kind == .expense ? transfer.accountID == account : transfer.toAccountID == account
    }

    /// 帳本已經記了轉帳或支出，帳單是同一筆錢的另一邊
    private func isOtherSide(_ row: ImportRow, of e: ExistingEntry, on date: Date) -> Bool {
        if e.kind == .transfer { return row.kind != .transfer && isLeg(row, of: e) && dayDistance(date, e.date) <= 2 }
        let opposite = (row.kind == .income && e.kind == .expense) || (row.kind == .expense && e.kind == .income)
        guard opposite, let mine = row.accountID, let theirs = e.accountID, mine != theirs else { return false }
        return dayDistance(date, e.date) <= 2 && TransferHints.mentionsTransfer(row.title + " " + row.note + " " + e.title)
    }

    private func sameTitle(_ a: String, _ b: String) -> Bool {
        let x = titleKey(a), y = titleKey(b)
        if x == y { return true }
        guard min(x.count, y.count) >= 2 else { return false }
        return x.localizedCaseInsensitiveContains(y) || y.localizedCaseInsensitiveContains(x)
    }

    private func dayDistance(_ a: Date, _ b: Date) -> Int {
        abs(calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: b)).day ?? .max)
    }

    // MARK: 小工具

    private static func cents(_ amount: Double) -> Int { Int((amount * 100).rounded()) }

    private static func sameAmount(_ a: Double?, _ b: Double) -> Bool { a.map { cents($0) == cents(b) } ?? false }

    private static func sameCurrency(_ a: String, _ b: String) -> Bool {
        let twd: Set<String> = ["TWD", "NTD", "NT$", "台幣", "臺幣", "新台幣", "新臺幣"]
        return a == b.uppercased() || (twd.contains(a) && twd.contains(b.uppercased()))
    }

    /// 文字裡最後一段剛好四位的數字，例如「*1234」「台新1234」
    static func last4(in text: String) -> String {
        text.split { !($0.isASCII && $0.isNumber) }.last { $0.count == 4 && !$0.hasPrefix("20") }.map(String.init) ?? ""
    }
}
