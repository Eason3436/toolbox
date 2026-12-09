import Foundation
import SQLite3

/// 搜尋文件：一頁一筆（標題、所在位置、內文）
struct SearchDocument: Sendable, Equatable {
    var pageID: String
    var title: String
    /// 所在位置，例如「學校 › 上課筆記」
    var path: String
    var body: String
    var lastEdited: Date
    var kind: PageKind
}

struct SearchHit: Sendable, Equatable, Identifiable {
    var id: String { pageID }
    var pageID: String
    var title: String
    var path: String
    var snippet: String?
    var lastEdited: Date
    var score: Double
    var source: Source

    enum Source: Sendable, Equatable { case keyword, semantic, both }
}

/// 本機全文索引：SQLite FTS5（trigram 斷詞，中文不用另外斷詞也能找子字串）。
/// 這是可重建的衍生資料，不是筆記的權威來源；壞了就刪掉重建。
actor FTSIndex {
    private var db: OpaquePointer?
    private let url: URL
    private(set) var usesTrigram = true

    static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "Folio-search.sqlite")
    }

    init(url: URL = FTSIndex.defaultURL) {
        self.url = url
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static func text(_ stmt: OpaquePointer?, _ column: Int32) -> String {
        guard let pointer = sqlite3_column_text(stmt, column) else { return "" }
        return String(cString: pointer)
    }

    private func open() -> OpaquePointer? {
        if let db { return db }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path(percentEncoded: false), &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            return nil
        }
        db = handle
        if exec("CREATE VIRTUAL TABLE IF NOT EXISTS docs USING fts5(page_id UNINDEXED, title, path, body, edited UNINDEXED, kind UNINDEXED, tokenize='trigram')") == false {
            // 系統的 SQLite 沒有 trigram：退回 unicode61（中文只能整段比對，靠下面的 LIKE 補）
            usesTrigram = false
            _ = exec("CREATE VIRTUAL TABLE IF NOT EXISTS docs USING fts5(page_id UNINDEXED, title, path, body, edited UNINDEXED, kind UNINDEXED)")
        }
        return db
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        guard let db else { return false }
        return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    func upsert(_ docs: [SearchDocument]) {
        guard !docs.isEmpty, let db = open() else { return }
        exec("BEGIN")
        var del: OpaquePointer?
        var ins: OpaquePointer?
        sqlite3_prepare_v2(db, "DELETE FROM docs WHERE page_id = ?", -1, &del, nil)
        sqlite3_prepare_v2(db, "INSERT INTO docs(page_id, title, path, body, edited, kind) VALUES (?, ?, ?, ?, ?, ?)", -1, &ins, nil)
        for doc in docs {
            sqlite3_bind_text(del, 1, doc.pageID, -1, Self.transient)
            sqlite3_step(del)
            sqlite3_reset(del)
            sqlite3_bind_text(ins, 1, doc.pageID, -1, Self.transient)
            sqlite3_bind_text(ins, 2, doc.title, -1, Self.transient)
            sqlite3_bind_text(ins, 3, doc.path, -1, Self.transient)
            sqlite3_bind_text(ins, 4, doc.body, -1, Self.transient)
            sqlite3_bind_double(ins, 5, doc.lastEdited.timeIntervalSince1970)
            sqlite3_bind_text(ins, 6, doc.kind.rawValue, -1, Self.transient)
            sqlite3_step(ins)
            sqlite3_reset(ins)
        }
        sqlite3_finalize(del)
        sqlite3_finalize(ins)
        exec("COMMIT")
    }

    func remove(_ pageIDs: [String]) {
        guard !pageIDs.isEmpty, let db = open() else { return }
        exec("BEGIN")
        var del: OpaquePointer?
        sqlite3_prepare_v2(db, "DELETE FROM docs WHERE page_id = ?", -1, &del, nil)
        for id in pageIDs {
            sqlite3_bind_text(del, 1, id, -1, Self.transient)
            sqlite3_step(del)
            sqlite3_reset(del)
        }
        sqlite3_finalize(del)
        exec("COMMIT")
    }

    func removeAll() {
        guard open() != nil else { return }
        exec("DELETE FROM docs")
    }

    func count() -> Int {
        guard let db = open() else { return 0 }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT count(*) FROM docs", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    /// 關鍵字搜尋：每個詞都要出現在標題、位置或內文（LIKE 在 trigram 表上三個字以上會用索引，兩個字的中文詞也找得到）
    func search(_ query: String, limit: Int = 60) -> [SearchHit] {
        let terms = SearchText.terms(query)
        guard !terms.isEmpty, let db = open() else { return [] }
        let condition = terms.map { _ in "(title LIKE ? ESCAPE '\\' OR path LIKE ? ESCAPE '\\' OR body LIKE ? ESCAPE '\\')" }.joined(separator: " AND ")
        let sql = "SELECT page_id, title, path, body, edited FROM docs WHERE \(condition) LIMIT 400"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        var index: Int32 = 1
        for term in terms {
            let pattern = "%" + SearchText.escapeLike(term) + "%"
            for _ in 0..<3 {
                sqlite3_bind_text(stmt, index, pattern, -1, Self.transient)
                index += 1
            }
        }
        var hits: [SearchHit] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = Self.text(stmt, 0)
            let title = Self.text(stmt, 1)
            let path = Self.text(stmt, 2)
            let body = Self.text(stmt, 3)
            let edited = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
            let score = SearchText.score(title: title, path: path, body: body, terms: terms, edited: edited)
            hits.append(SearchHit(pageID: id, title: title, path: path,
                                  snippet: SearchText.snippet(in: body, terms: terms),
                                  lastEdited: edited, score: score, source: .keyword))
        }
        hits.sort { $0.score > $1.score }
        return Array(hits.prefix(limit))
    }

    /// 給跨筆記問答等後續功能用：取出指定頁面的內文
    func body(of pageID: String) -> String? {
        guard let db = open() else { return nil }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT body FROM docs WHERE page_id = ? LIMIT 1", -1, &stmt, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_text(stmt, 1, pageID, -1, Self.transient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return Self.text(stmt, 0)
    }

    /// 整個索引檔刪掉（清除快取、登出時）
    func destroy() {
        sqlite3_close(db)
        db = nil
        for suffix in ["", "-wal", "-shm", "-journal"] {
            try? FileManager.default.removeItem(at: URL(filePath: url.path(percentEncoded: false) + suffix))
        }
    }
}

/// 搜尋字串處理（純函式，有單元測試）
enum SearchText {
    static func terms(_ query: String) -> [String] {
        let separators = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ",，、。；;：:？?！!「」『』\"'()（）"))
        var seen = Set<String>()
        var result: [String] = []
        for part in query.components(separatedBy: separators) {
            let term = part.trimmingCharacters(in: .whitespaces).lowercased()
            guard !term.isEmpty, !seen.contains(term) else { continue }
            seen.insert(term)
            result.append(term)
        }
        return result
    }

    static func escapeLike(_ term: String) -> String {
        term.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    /// 標題命中最重，其次位置，內文依次數加分；最近編輯的略微加分
    static func score(title: String, path: String, body: String, terms: [String], edited: Date, now: Date = .now) -> Double {
        let t = title.lowercased(), p = path.lowercased(), b = body.lowercased()
        var score = 0.0
        for term in terms {
            if t == term { score += 12 } else if t.contains(term) { score += 8 }
            if p.contains(term) { score += 3 }
            let count = occurrences(of: term, in: b)
            if count > 0 { score += 2 + Double(min(count - 1, 4)) * 0.5 }
        }
        let days = max(0, now.timeIntervalSince(edited) / 86_400)
        score += max(0, 1.5 - days / 60)
        return score
    }

    static func occurrences(of term: String, in text: String) -> Int {
        guard !term.isEmpty else { return 0 }
        var count = 0
        var range = text.startIndex..<text.endIndex
        while let found = text.range(of: term, options: [], range: range) {
            count += 1
            range = found.upperBound..<text.endIndex
        }
        return count
    }

    static func snippet(in text: String, terms: [String], radius: Int = 36) -> String? {
        for term in terms {
            guard let range = text.range(of: term, options: .caseInsensitive) else { continue }
            let start = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(range.upperBound, offsetBy: radius * 2, limitedBy: text.endIndex) ?? text.endIndex
            var result = String(text[start..<end]).replacingOccurrences(of: "\n", with: " ")
            if start > text.startIndex { result = "…" + result }
            if end < text.endIndex { result += "…" }
            return result
        }
        let head = text.replacingOccurrences(of: "\n", with: " ").prefix(radius * 3)
        return head.isEmpty ? nil : String(head)
    }
}
