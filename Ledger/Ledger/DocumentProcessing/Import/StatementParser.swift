import Foundation

/// 帳單檔裡的一筆，欄位照檔案寫的，還沒對到帳戶和分類
struct StatementRecord: Hashable, Sendable {
    /// 檔案裡的第幾列（從 1 開始，含標題列）
    var line: Int
    var date: Date?
    var hasTime = false
    var title = ""
    /// 一律是正數
    var amount: Double?
    /// nil：檔案沒寫是收入還是支出
    var kind: EntryKind?
    var category = ""
    var subcategory = ""
    var account = ""
    var toAccount = ""
    var note = ""
    var currency = ""
}

/// 表格 → 交易：認欄位名稱，不綁特定銀行。App 自己匯出的 CSV 也走這裡。
enum StatementParser {
    enum ParseError: LocalizedError, Equatable {
        case noHeader, empty
        var errorDescription: String? {
            switch self {
            case .noHeader: "找不到日期和金額的欄位。第一列要有欄位名稱，例如「日期、名稱、金額」。"
            case .empty: "檔案裡沒有交易。"
            }
        }
    }

    enum Column: CaseIterable {
        case date, time, title, amount, debit, credit, kind, category, subcategory, account, toAccount, note, currency

        /// 完全一樣的名稱
        var names: [String] {
            switch self {
            case .date: ["日期", "交易日期", "消費日期", "交易日", "消費日", "入帳日期", "入帳日", "記帳日", "帳務日期", "交易時間", "DATE"]
            case .time: ["時間", "交易時刻", "TIME"]
            case .title: ["名稱", "商家", "商店名稱", "特店名稱", "商店", "消費明細", "交易明細", "交易說明", "消費說明", "說明",
                          "摘要", "交易摘要", "項目", "品名", "交易對象", "TITLE", "NAME", "DESCRIPTION", "MERCHANT"]
            case .amount: ["金額", "交易金額", "消費金額", "台幣金額", "臺幣金額", "新臺幣金額", "新台幣金額", "刷卡金額", "付款金額", "AMOUNT"]
            case .debit: ["支出", "支出金額", "提出", "提款", "提款金額", "轉出", "轉出金額", "借方", "扣款金額", "DEBIT", "WITHDRAWAL"]
            case .credit: ["收入", "收入金額", "存入", "存款", "存入金額", "存款金額", "轉入", "轉入金額", "貸方", "CREDIT", "DEPOSIT"]
            case .kind: ["類型", "收支", "收支別", "交易類型", "交易類別", "TYPE"]
            case .category: ["分類", "類別", "主分類", "CATEGORY"]
            case .subcategory: ["子分類", "SUBCATEGORY"]
            case .account: ["帳戶", "帳戶名稱", "扣款帳戶", "付款帳戶", "轉出帳戶", "ACCOUNT"]
            case .toAccount: ["轉入帳戶", "對方帳戶"]
            case .note: ["備註", "附註", "附言", "註記", "NOTE", "NOTES", "MEMO"]
            case .currency: ["幣別", "貨幣", "交易幣別", "CURRENCY"]
            }
        }
    }

    static func records(from rows: [[String]], calendar: Calendar = .current) throws -> [StatementRecord] {
        // 銀行常在前面放幾列帳號、期間，標題列不一定在第一列
        guard let headerIndex = rows.prefix(30).firstIndex(where: { isHeader(columns(of: $0)) }) else { throw ParseError.noHeader }
        let header = columns(of: rows[headerIndex])
        let amountHeader = header[.amount].map { rows[headerIndex][$0] } ?? ""
        // 「消費金額」「刷卡金額」是信用卡帳單：正數是花掉的錢，負數是退款
        let isCardStatement = amountHeader.contains("消費") || amountHeader.contains("刷卡")

        var records: [StatementRecord] = []
        var signed: [Double?] = []
        for (offset, row) in rows.enumerated().dropFirst(headerIndex + 1) {
            func value(_ column: Column) -> String {
                guard let i = header[column], i < row.count else { return "" }
                return row[i]
            }
            var record = StatementRecord(line: offset + 1)
            var parsed = StatementValue.date(value(.date), calendar: calendar)
            if let day = parsed, !day.hasTime, !value(.time).isEmpty,
               let full = StatementValue.date(value(.date) + " " + value(.time), calendar: calendar) { parsed = full }
            record.date = parsed?.date
            record.hasTime = parsed?.hasTime ?? false

            var amount = StatementValue.amount(value(.amount))
            let debit = StatementValue.amount(value(.debit)) ?? 0
            let credit = StatementValue.amount(value(.credit)) ?? 0
            if amount == nil, debit != 0 || credit != 0 {
                record.kind = abs(debit) >= abs(credit) ? .expense : .income
                record.amount = abs(debit) >= abs(credit) ? abs(debit) : abs(credit)
                amount = nil
            } else {
                record.amount = amount.map { abs($0) }
                record.kind = kind(value(.kind))
            }
            // 小計、頁尾、空白列：日期和金額都沒有就不是交易
            guard record.date != nil || record.amount != nil else { continue }
            if record.date == nil, ["合計", "小計", "總計", "TOTAL"].contains(where: { word in
                row.contains { $0.uppercased().hasPrefix(word) }
            }) { continue }

            record.title = value(.title)
            record.note = value(.note)
            if record.title.isEmpty { record.title = record.note }
            record.category = value(.category)
            record.subcategory = value(.subcategory)
            record.account = value(.account)
            record.toAccount = value(.toAccount)
            record.currency = value(.currency).uppercased()
            records.append(record)
            signed.append(amount)
        }
        guard !records.isEmpty else { throw ParseError.empty }

        // 只有一個金額欄、又沒寫收支：看正負號。整份都沒有負數就看不出方向，留給使用者確認
        let hasNegative = signed.contains { ($0 ?? 0) < 0 }
        for i in records.indices where records[i].kind == nil {
            guard let value = signed[i] else { continue }
            if isCardStatement {
                records[i].kind = value < 0 ? .income : .expense
            } else if hasNegative {
                records[i].kind = value < 0 ? .expense : .income
            }
        }
        return records
    }

    private static func isHeader(_ columns: [Column: Int]) -> Bool {
        columns[.date] != nil && (columns[.amount] != nil || columns[.debit] != nil || columns[.credit] != nil)
    }

    private static func columns(of row: [String]) -> [Column: Int] {
        let names = row.map { cell -> String in
            var s = ReceiptLayoutParser.normalize(cell).uppercased().replacingOccurrences(of: " ", with: "")
            // 「金額(TWD)」「提款(元)」只看括號前面
            if let i = s.firstIndex(of: "("), i != s.startIndex { s = String(s[..<i]) }
            return s
        }
        var result: [Column: Int] = [:]
        for column in Column.allCases {
            // 照名稱的優先順序找：有「交易日期」又有「入帳日期」時用交易日期
            result[column] = column.names.lazy.compactMap { name in names.firstIndex(of: name) }.first
        }
        return result
    }

    private static func kind(_ text: String) -> EntryKind? {
        let t = text.uppercased()
        if t.isEmpty { return nil }
        if t.contains("轉帳") || t.contains("TRANSFER") { return .transfer }
        if ["支出", "消費", "扣款", "提款", "EXPENSE", "DEBIT"].contains(where: { t.contains($0) }) { return .expense }
        if ["收入", "存入", "入帳", "退款", "INCOME", "CREDIT"].contains(where: { t.contains($0) }) { return .income }
        return nil
    }
}
