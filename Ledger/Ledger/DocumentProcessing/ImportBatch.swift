import Foundation

/// 一份批次檔解析完的結果，等使用者確認
struct ImportBatch: Sendable {
    enum Origin: Sendable {
        /// 帳單檔（CSV）：照預覽的列新增交易
        case statement
        case ledgerBackup(Backup.File)
        case cashew(URL)
    }

    var origin: Origin
    var fileName: String
    var rows: [ImportRow]
    var mergedTransfers = 0
    /// 交易以外也會加入的東西，例如「2 個帳戶」
    var extras: [String] = []

    /// 備份檔照原樣還原，只能改名稱、金額、日期、備註，不能改帳戶與分類
    var allowsMapping: Bool {
        if case .statement = origin { return true }
        return false
    }

    var total: Int { rows.count }
    var includedCount: Int { rows.count { $0.isIncluded } }
    func count(_ status: ImportRow.Status) -> Int { rows.count { $0.status == status } }
}
