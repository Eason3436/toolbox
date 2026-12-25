import Foundation
import SwiftData

/// 解析完的結果
enum DocumentOutcome: Sendable {
    case entry(EntryDraft)
    case batch(ImportBatch)

    /// 單筆恢復成原始文件再飛進表單；批次停在字元矩陣再排成交易列
    var ending: ScanMotion.Ending {
        switch self {
        case .entry: .document
        case .batch: .matrix
        }
    }
}

/// 文件 → 結果。只叫既有的服務（ReceiptService、NoticeParser、Backup、CashewImporter），
/// 不碰動畫；只讀帳本來比對，不寫入。
@MainActor
enum DocumentParser {
    enum ParseError: LocalizedError {
        case unsupported(DocumentSource.Kind)
        case unreadable
        case noAmount

        var errorDescription: String? {
            switch self {
            case .unsupported(let kind): kind.unsupportedMessage
            case .unreadable: "讀不到這個檔案的內容。"
            case .noAmount: "看不出金額，換一張清楚一點的，或直接手動輸入。"
            }
        }
    }

    typealias StageReporter = @MainActor (DocumentProcessingState) -> Void

    static func parse(_ source: DocumentSource, report: StageReporter) async throws -> DocumentOutcome {
        guard source.kind.isSupported else { throw ParseError.unsupported(source.kind) }
        report(.scanning)
        switch (source.kind, source.content) {
        case (.photo, .image(let data)):
            return .entry(try await parsePhoto(data, report: report))
        case (.photo, .file(let url)):
            guard let data = try? await read(url) else { throw ParseError.unreadable }
            return .entry(try await parsePhoto(data, report: report))
        case (.csv, .file(let url)):
            return .batch(try await parseStatement(url, name: source.name, report: report))
        case (.ledgerBackup, .file(let url)):
            let file = try await Task.detached(priority: .userInitiated) { try Backup.decode(Data(contentsOf: url)) }.value
            try Task.checkCancellation()
            report(.extracting)
            return .batch(Backup.preview(file, fileName: source.name))
        case (.cashewBackup, .file(let url)):
            report(.extracting)
            // 幾千筆交易的備份檔要跑一陣子，不占用主執行緒，動畫才不會卡
            let container = Store.container
            return .batch(try await Task.detached(priority: .userInitiated) {
                try CashewImporter.preview(url, fileName: source.name, container: container)
            }.value)
        default:
            throw ParseError.unsupported(source.kind)
        }
    }

    // MARK: 照片

    static func parsePhoto(_ data: Data, report: StageReporter) async throws -> EntryDraft {
        let observations = try await ReceiptService.recognizeObservations(data)
        try Task.checkCancellation()
        report(.extracting)
        let lines = ReceiptLayoutParser.lines(from: observations)
        let text = lines.map { $0.map(\.text).joined(separator: " ") }.joined(separator: "\n")
        switch PhotoTextKind.classify(text, layout: ReceiptLayoutParser.parse(lines)) {
        case .receipt: return try await receiptDraft(observations, text: text)
        case .payment: return try await paymentDraft(observations, text: text, lines: lines)
        }
    }

    private static func receiptDraft(_ observations: [ReceiptLayoutParser.Observation], text: String) async throws -> EntryDraft {
        let (receipt, category) = try await ReceiptService.analyze(observations: observations, income: false)
        var draft = EntryDraft(receipt: receipt, amount: receipt.total, merchant: receipt.store, date: receipt.parsedDate)
        draft.categoryName = category
        draft.payMethod = PayMethod.detect(in: text)
        draft.text = text
        draft.regions = DocumentFieldLocator.regions(amount: receipt.total, merchant: receipt.store, dateText: receipt.date, in: observations)
        return draft
    }

    /// 付款成功頁、銀行通知的截圖：跟捷徑「從通知記帳」用同一個解析器
    private static func paymentDraft(_ observations: [ReceiptLayoutParser.Observation], text: String,
                                     lines: [ReceiptLayoutParser.Line]) async throws -> EntryDraft {
        let dateText = lines.lazy.map { $0.map(\.text).joined(separator: " ") }.first { StatementValue.date($0) != nil } ?? ""
        let date = StatementValue.date(dateText)?.date
        guard let notice = await NoticeParser.parse(text, categories: Store.categories().map(\.name), date: date ?? .now) else {
            throw ParseError.noAmount
        }
        var merchant = PayMethod.strip(from: notice.merchant)
        // 規則備援認不出商家時會填這個，留白讓使用者填比較好
        if merchant == "銀行通知" || merchant == "未知商家" { merchant = "" }
        var draft = EntryDraft(amount: notice.amount, merchant: merchant, date: date, isIncome: notice.isIncome)
        draft.currency = notice.currency
        draft.categoryName = notice.categoryName
        draft.cardLast4 = notice.cardLast4
        draft.payMethod = PayMethod.detect(in: text)
        draft.text = text
        if TransferHints.isWalletTopUp(text) || TransferHints.isCardPayment(text) {
            draft.notice = "這看起來是自己帳戶之間的轉帳。記成支出，會跟之後的消費重複計算。"
        }
        draft.regions = DocumentFieldLocator.regions(amount: notice.amount, merchant: merchant, dateText: dateText, in: observations)
        return draft
    }

    // MARK: 帳單檔

    private static func parseStatement(_ url: URL, name: String, report: StageReporter) async throws -> ImportBatch {
        let records = try await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url), let text = decodeText(data) else { throw ParseError.unreadable }
            return try StatementParser.records(from: CSVTable.rows(from: text))
        }.value
        try Task.checkCancellation()
        report(.extracting)
        return try await ImportPlanner.batch(records, fileName: name)
    }

    /// UTF-8（含 BOM）、UTF-16，再來是台灣銀行常用的 Big5
    nonisolated static func decodeText(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        if let text = String(data: data, encoding: .utf8) { return text }
        for encoding in [CFStringEncodings.dosChineseTrad, .big5_HKSCS_1999, .big5] {
            let raw = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue))
            if let text = String(data: data, encoding: String.Encoding(rawValue: raw)) { return text }
        }
        return nil
    }

    private static func read(_ url: URL) async throws -> Data {
        try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value
    }
}
