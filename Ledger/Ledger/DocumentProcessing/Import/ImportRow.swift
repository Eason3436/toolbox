import Foundation

/// 匯入預覽裡的一筆：已經對好帳戶和分類，還沒寫進帳本
struct ImportRow: Identifiable, Equatable, Sendable {
    /// 需要使用者看一眼的原因
    enum Issue: Equatable, Hashable, Sendable {
        case missingDate
        case missingAmount
        case unclearDirection
        case unknownAccount(String)
        case foreignCurrency(String)
        /// 帳本裡同一天有同金額、但名稱不同的記帳
        case similarEntry(String)
        /// 同一份檔案裡有一模一樣的列
        case repeatedInFile
        /// 看起來是自己帳戶之間的資金移轉
        case possibleTransfer(String)
    }

    enum Status: Equatable, Sendable {
        case ready, needsReview, duplicate
    }

    let id: UUID
    /// 備份檔裡的原始識別碼（Ledger 的 id、Cashew 的 transaction_pk）；帳單檔沒有
    var sourceKey: String?
    var date: Date?
    var title: String
    var amount: Double?
    var kind: EntryKind
    var accountID: UUID?
    var toAccountID: UUID?
    var categoryID: UUID?
    /// 備份檔裡的帳戶、分類可能還沒建立，只能先顯示名稱
    var accountName = ""
    var categoryName = ""
    var note = ""
    /// 跟帳本裡哪一筆重複
    var duplicateOf: String?
    var issues: [Issue] = []
    var isIncluded = false
    var isEdited = false

    init(id: UUID = UUID(), sourceKey: String? = nil, date: Date?, title: String, amount: Double?, kind: EntryKind) {
        self.id = id
        self.sourceKey = sourceKey
        self.date = date
        self.title = title
        self.amount = amount
        self.kind = kind
    }

    var status: Status {
        if duplicateOf != nil { return .duplicate }
        return issues.isEmpty ? .ready : .needsReview
    }

    /// 欄位夠不夠寫成一筆交易
    var isComplete: Bool {
        guard date != nil, let amount else { return false }
        // 備份檔照原樣還原：金額是 0 的、看不到帳戶的轉帳都不能漏掉
        if sourceKey != nil { return true }
        guard amount > 0 else { return false }
        if kind == .transfer {
            guard let accountID, let toAccountID else { return false }
            return accountID != toAccountID
        }
        return true
    }

    /// 使用者改過這一筆：提醒視為看過了，補齊欄位就勾起來
    mutating func markReviewed() {
        isEdited = true
        duplicateOf = nil
        issues = []
        if date == nil { issues.append(.missingDate) }
        if amount == nil || amount == 0 { issues.append(.missingAmount) }
        isIncluded = isComplete
    }
}
