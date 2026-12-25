import Foundation
import UniformTypeIdentifiers

/// 要處理的一份文件
struct DocumentSource: Identifiable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        /// 發票照片、付款或銀行通知的截圖
        case photo
        case csv
        /// Ledger 自己的 JSON 備份
        case ledgerBackup
        case cashewBackup
        case spreadsheet
        case pdf
        case unknown

        /// 目前解析得了的格式。新增格式：在 `DocumentParser` 加一個 case，再從這裡打開
        var isSupported: Bool {
            switch self {
            case .photo, .csv, .ledgerBackup, .cashewBackup: true
            case .spreadsheet, .pdf, .unknown: false
            }
        }

        var symbol: String {
            switch self {
            case .photo: "doc.text.viewfinder"
            case .csv, .spreadsheet: "tablecells"
            case .ledgerBackup: "externaldrive"
            case .cashewBackup: "cylinder.split.1x2"
            case .pdf: "doc.richtext"
            case .unknown: "doc"
            }
        }

        /// 還不支援時告訴使用者可以怎麼做
        var unsupportedMessage: String {
            switch self {
            case .spreadsheet: "還不能直接讀 Excel 檔。在 Excel 或 Numbers 另存成 CSV 再匯入。"
            case .pdf: "還不能讀 PDF 帳單。銀行網站如果可以下載 CSV，請改用 CSV。"
            default: "不認得這種檔案。可以匯入 CSV、Ledger 備份（JSON）和 Cashew 備份（SQL）。"
            }
        }

        static func detect(_ url: URL) -> Kind {
            switch url.pathExtension.lowercased() {
            case "csv", "tsv", "txt": .csv
            case "json": .ledgerBackup
            case "sql", "sqlite", "db": .cashewBackup
            case "xls", "xlsx", "numbers", "ods": .spreadsheet
            case "pdf": .pdf
            case let ext where UTType(filenameExtension: ext)?.conforms(to: .image) == true: .photo
            default: .unknown
            }
        }
    }

    enum Content: Sendable {
        case image(Data)
        case file(URL)
    }

    let id = UUID()
    let kind: Kind
    let content: Content
    /// 顯示用的檔名；照片沒有
    var name = ""

    static func photo(_ data: Data) -> DocumentSource { DocumentSource(kind: .photo, content: .image(data)) }

    /// 先複製到暫存資料夾：解析和確認之間可能隔很久，那時已經沒有原檔的讀取權限
    /// - Parameter fallback: 副檔名認不出來時當成哪一種（使用者已經說要匯入 Cashew 備份）
    static func importing(_ url: URL, fallback: Kind = .unknown) throws -> DocumentSource {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let folder = URL.temporaryDirectory.appending(path: "document-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: copy)
        let detected = Kind.detect(url)
        return DocumentSource(kind: detected == .unknown ? fallback : detected, content: .file(copy), name: url.lastPathComponent)
    }

    /// 處理完或取消後刪掉暫存的副本，不留使用者的帳單
    func removeTemporaryCopy() {
        guard case .file(let url) = content else { return }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// 等待時的說明；照真實階段給，不寫百分比
    func statusText(for state: DocumentProcessingState) -> String {
        switch state {
        case .idle: ""
        case .preparing: kind == .photo ? "正在讀取照片" : "正在讀取檔案"
        case .scanning: kind == .photo ? "正在辨識文字" : "正在讀取內容"
        case .extracting: kind == .photo ? "正在整理交易資訊" : "正在比對帳本"
        case .reviewing: "整理好了"
        case .saving: "正在寫入帳本"
        case .completed: "完成"
        case .failed: "沒有完成"
        case .cancelled: "已取消"
        }
    }
}
