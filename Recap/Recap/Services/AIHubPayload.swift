import Foundation

// 送到 AI Hub（後端 Edge Function `recap-sync`）的課堂資料。
// 這個檔案只用 Foundation、不碰 App 的模型，Linux 也能跑測試；App 那邊由 `AIHubSync` 把 Lecture 轉成 `AIHubLectureSource`。
//
// 規則（後端白名單，見 AI Hub 任務 ac4e3f2b 的 recap_sync_api_spec）：
// - 只送課堂（kind 由後端固定成 lecture），不送日常錄音
// - 不送任何音檔、也不送原始辨識的 `transcript`；校正版逐字稿一定附 `transcript_version`
// - 省略的長文欄位後端會保留舊值；同一個 id 重送只會更新

/// 一堂課要同步的內容（從 Lecture 取出、只有基本型別）
struct AIHubLectureSource: Sendable {
    struct Line: Sendable {
        var source: String
        var corrected: String?
    }

    struct Summary: Sendable {
        var title: String
        var overview: String
        var keyPoints: [String]
        var terms: [String]
        var todos: [String]
        var examPoints: [String]
        var generatedAt: Date
    }

    var id: UUID
    /// 台灣日期 yyyy-MM-dd（App 存這堂課的那一天）
    var day: String
    var title: String
    /// nil＝沒有科目（一般）
    var subject: String?
    var start: Date
    var end: Date?
    /// 下課後還要轉文字（還沒好）
    var waitingForTranscription: Bool
    /// 音檔（依時間排好）、句子標的音檔、之前記下來的：音檔過了保留天數會刪掉，ID 先記住
    var recordingIDs: [String]
    var lines: [Line]
    /// Claude 逐句校正完成、而且原文沒改過
    var correctionIsCurrent: Bool
    var correctionRevision: String?
    var correctionRules: Int?
    var correctedAt: Date?
    /// 舊版的中英合併（AI 合併）逐字稿
    var mergedTranscript: String?
    /// 新版課堂筆記（HTML）
    var notesHTML: String?
    var summary: Summary?
}

/// recap-sync 一堂課的 JSON（只會有白名單欄位）
struct AIHubLecturePayload: Encodable, Equatable, Sendable {
    var id: String
    var day: String
    var title: String
    var subject: String?
    var startsAt: String
    var endsAt: String?
    var recordingIDs: [String]
    var correctedTranscript: String?
    var transcriptVersion: String?
    var transcriptCorrectedAt: String?
    var lectureNote: String?
    var lectureNoteVersion: String?
    var lectureNoteUpdatedAt: String?
    var aiPoints: [String]?
    var examPoints: [String]?
    var todos: [String]?

    enum CodingKeys: String, CodingKey {
        case id, day, title, subject, todos
        case startsAt = "starts_at"
        case endsAt = "ends_at"
        case recordingIDs = "recording_ids"
        case correctedTranscript = "corrected_transcript"
        case transcriptVersion = "transcript_version"
        case transcriptCorrectedAt = "transcript_corrected_at"
        case lectureNote = "lecture_note"
        case lectureNoteVersion = "lecture_note_version"
        case lectureNoteUpdatedAt = "lecture_note_updated_at"
        case aiPoints = "ai_points"
        case examPoints = "exam_points"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(day, forKey: .day)
        try container.encode(title, forKey: .title)
        // 沒有科目就明確送 null：科目改回「一般」時後端也跟著清掉
        if let subject { try container.encode(subject, forKey: .subject) } else { try container.encodeNil(forKey: .subject) }
        try container.encode(startsAt, forKey: .startsAt)
        try container.encodeIfPresent(endsAt, forKey: .endsAt)
        try container.encode(recordingIDs, forKey: .recordingIDs)
        // 校正稿一定跟版本一起送；沒有版本就整組不送
        if let correctedTranscript, let transcriptVersion {
            try container.encode(correctedTranscript, forKey: .correctedTranscript)
            try container.encode(transcriptVersion, forKey: .transcriptVersion)
            try container.encodeIfPresent(transcriptCorrectedAt, forKey: .transcriptCorrectedAt)
        }
        if let lectureNote {
            try container.encode(lectureNote, forKey: .lectureNote)
            try container.encodeIfPresent(lectureNoteVersion, forKey: .lectureNoteVersion)
            try container.encodeIfPresent(lectureNoteUpdatedAt, forKey: .lectureNoteUpdatedAt)
        }
        try container.encodeIfPresent(aiPoints, forKey: .aiPoints)
        try container.encodeIfPresent(examPoints, forKey: .examPoints)
        try container.encodeIfPresent(todos, forKey: .todos)
    }
}

enum AIHubPayload {
    // MARK: 後端限制

    static let maxBatchItems = 20
    static let maxSingleBytes = 524_288
    static let maxBatchBytes = 2_097_152
    static let maxCorrectedChars = 300_000
    static let maxNoteChars = 200_000
    static let maxRecordingIDs = 50
    static let maxRecordingIDLength = 128
    static let maxPoints = 200
    static let maxPointChars = 2_000
    static let maxTitleChars = 300
    static let maxSubjectChars = 200

    /// 送出的欄位名稱只能是這些（測試會檢查）
    static let allowedKeys: Set<String> = [
        "id", "day", "title", "subject", "starts_at", "ends_at", "recording_ids",
        "corrected_transcript", "transcript_version", "transcript_corrected_at",
        "lecture_note", "lecture_note_version", "lecture_note_updated_at",
        "ai_points", "exam_points", "todos",
    ]

    /// 舊資料（音檔已刪、句子也沒標音檔）找不到錄音 ID 時用課堂自己的 ID 代替
    static func fallbackRecordingID(_ id: UUID) -> String { "lecture:\(id.uuidString)" }

    // MARK: 建立

    /// 還沒下課、還在等轉文字、什麼內容都沒有的課不同步（回傳 nil）
    static func make(_ source: AIHubLectureSource) -> AIHubLecturePayload? {
        guard let end = source.end, !source.waitingForTranscription else { return nil }
        let transcript = correctedTranscript(source)
        let note = lectureNote(source)
        guard transcript != nil || note != nil || source.summary != nil else { return nil }

        let title = clamp(source.title.trimmingCharacters(in: .whitespacesAndNewlines), maxTitleChars)
        let subject = source.subject.map { clamp($0, maxSubjectChars) }.flatMap { $0.isEmpty ? nil : $0 }
        let points = source.summary.map { summary in
            (keyPoints: clampPoints(summary.keyPoints), examPoints: clampPoints(summary.examPoints), todos: clampPoints(summary.todos))
        }
        return AIHubLecturePayload(
            id: source.id.uuidString,
            day: source.day,
            title: title.isEmpty ? "課堂" : title,
            subject: subject,
            startsAt: timestamp(source.start),
            endsAt: timestamp(max(end, source.start)),
            recordingIDs: recordingIDs(source.recordingIDs, lectureID: source.id),
            correctedTranscript: transcript?.text,
            transcriptVersion: transcript?.version,
            transcriptCorrectedAt: transcript?.correctedAt.map(timestamp),
            lectureNote: note?.text,
            lectureNoteVersion: note?.version,
            lectureNoteUpdatedAt: note?.updatedAt.map(timestamp),
            aiPoints: points?.keyPoints,
            examPoints: points?.examPoints,
            todos: points?.todos
        )
    }

    /// 校正版逐字稿：Claude 逐句校正（原文沒變才算）優先，其次是舊版的 AI 中英合併稿；都沒有就不送（原文不送）
    static func correctedTranscript(_ source: AIHubLectureSource) -> (text: String, version: String, correctedAt: Date?)? {
        if source.correctionIsCurrent, source.lines.contains(where: { $0.corrected != nil }) {
            // 跟 App 顯示的校正版一樣：沒改的句子照原句，被清成空字串的雜訊不要
            let text = source.lines.map { $0.corrected ?? $0.source }
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: "\n")
            guard !text.isEmpty else { return nil }
            var version = "claude-rules\(source.correctionRules ?? 1)"
            if let revision = source.correctionRevision, !revision.isEmpty { version += "-src\(revision)" }
            return (text, clamp(version, 120), source.correctedAt)
        }
        if let merged = source.mergedTranscript?.trimmingCharacters(in: .whitespacesAndNewlines), !merged.isEmpty {
            return (merged, "recap-merged-v1", nil)
        }
        return nil
    }

    /// 新版課堂筆記（Markdown）：詳細筆記優先，沒有就用重點整理
    static func lectureNote(_ source: AIHubLectureSource) -> (text: String, version: String, updatedAt: Date?)? {
        if let html = source.notesHTML, !html.isEmpty {
            let markdown = NotesMarkdown.fromHTML(html)
            if !markdown.isEmpty { return (markdown, "recap-notes-md\(NotesMarkdown.version)", nil) }
        }
        if let summary = source.summary {
            let markdown = summaryMarkdown(summary)
            if !markdown.isEmpty { return (markdown, "recap-summary-md1", summary.generatedAt) }
        }
        return nil
    }

    static func summaryMarkdown(_ summary: AIHubLectureSource.Summary) -> String {
        var parts: [String] = []
        let title = summary.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { parts.append("# \(title)") }
        let overview = summary.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !overview.isEmpty { parts.append(overview) }
        func list(_ heading: String, _ items: [String]) {
            let clean = items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard !clean.isEmpty else { return }
            parts.append("## \(heading)\n" + clean.map { "- \($0)" }.joined(separator: "\n"))
        }
        list("重點", summary.keyPoints)
        list("會考", summary.examPoints)
        list("術語", summary.terms)
        list("待辦", summary.todos)
        return parts.joined(separator: "\n\n")
    }

    static func recordingIDs(_ ids: [String], lectureID: UUID) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in ids {
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else { continue }
            // 太長就留後面（檔名在最後）
            let clipped = id.count > maxRecordingIDLength ? String(id.suffix(maxRecordingIDLength)) : id
            if seen.insert(clipped).inserted { result.append(clipped) }
            if result.count == maxRecordingIDs { break }
        }
        return result.isEmpty ? [fallbackRecordingID(lectureID)] : result
    }

    private static func clamp(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit)) : text
    }

    private static func clampPoints(_ items: [String]) -> [String] {
        items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(maxPoints)
            .map { clamp($0, maxPointChars) }
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    // MARK: 編碼、檢查、分批

    static func encode(_ payload: AIHubLecturePayload) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(payload)
    }

    /// 內容雜湊（FNV-1a 64）：內容沒變就不重送
    static func fingerprint(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    /// 超過後端上限的原因（nil＝可以送）。後端用 JavaScript 字串長度（UTF-16）算字數
    static func problem(_ payload: AIHubLecturePayload, encodedBytes: Int) -> String? {
        if let text = payload.correctedTranscript, text.utf16.count > maxCorrectedChars {
            return "校正版逐字稿太長（\(text.utf16.count) 字，上限 \(maxCorrectedChars)）"
        }
        if let note = payload.lectureNote, note.utf16.count > maxNoteChars {
            return "課堂筆記太長（\(note.utf16.count) 字，上限 \(maxNoteChars)）"
        }
        if encodedBytes > maxSingleBytes {
            return "這堂課的資料太大（\(encodedBytes / 1024) KB，上限 \(maxSingleBytes / 1024) KB）"
        }
        return nil
    }

    /// 依筆數與大小分批（保留順序），每批外層還要包 {"lectures":[…]}
    static func batches(sizes: [Int], maxItems: Int = maxBatchItems, maxBytes: Int = maxBatchBytes) -> [Range<Int>] {
        let overhead = 16
        var result: [Range<Int>] = []
        var start = 0
        var bytes = overhead
        for (index, size) in sizes.enumerated() {
            let count = index - start
            if count > 0, count >= maxItems || bytes + size + 1 > maxBytes {
                result.append(start..<index)
                start = index
                bytes = overhead
            }
            bytes += size + 1
        }
        if start < sizes.count { result.append(start..<sizes.count) }
        return result
    }

    static func batchBody(_ items: [Data]) -> Data {
        var body = Data(#"{"lectures":["#.utf8)
        for (index, item) in items.enumerated() {
            if index > 0 { body.append(contentsOf: Array(",".utf8)) }
            body.append(item)
        }
        body.append(contentsOf: Array("]}".utf8))
        return body
    }

    // MARK: 端點與回應

    /// 從 Supabase 專案網址（使用者在「AI Hub 同步」輸入的那個）組出 recap-sync 的網址；只接受 https
    static func endpoint(projectURL: String, path: String = "") -> URL? {
        var root = projectURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while root.hasSuffix("/") { root.removeLast() }
        if root.hasSuffix("/rest/v1") { root = String(root.dropLast(8)) }
        while root.hasSuffix("/") { root.removeLast() }
        guard !root.isEmpty, let url = URL(string: root + "/functions/v1/recap-sync" + path),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false else { return nil }
        return url
    }

    /// 後端錯誤 JSON 裡的說明
    static func errorMessage(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let text = String(decoding: data.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        let parts = ["error", "message", "detail", "details", "hint"].compactMap { key -> String? in
            if let text = object[key] as? String, !text.isEmpty { return text }
            if let list = object[key] as? [String], !list.isEmpty { return list.joined(separator: "；") }
            return nil
        }
        var unique: [String] = []
        for part in parts where !unique.contains(part) { unique.append(part) }
        return unique.isEmpty ? nil : unique.joined(separator: "：")
    }

    /// 成功回應裡的課堂 id（single：item；batch：items）
    static func acceptedIDs(_ data: Data) -> [String]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["ok"] as? Bool != false else { return nil }
        if let item = object["item"] as? [String: Any], let id = item["id"] as? String { return [id] }
        if let items = object["items"] as? [[String: Any]] { return items.compactMap { $0["id"] as? String } }
        return []
    }

    /// GET /status 的回應整理成一句話（找名稱裡有 lecture、document 的數字；格式不確定，寬鬆讀）
    static func statusSummary(_ data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return "連線成功" }
        var lectures: Int?
        var documents: Int?
        func visit(_ value: Any, key: String) {
            if let dict = value as? [String: Any] {
                for (child, inner) in dict.sorted(by: { $0.key < $1.key }) {
                    visit(inner, key: key.isEmpty ? child.lowercased() : key + "." + child.lowercased())
                }
            } else if let number = value as? NSNumber, !(value is Bool) {
                let int = number.intValue
                if key.contains("lecture"), lectures == nil { lectures = int }
                if key.contains("document") || key.contains("indexed"), documents == nil { documents = int }
            }
        }
        visit(object, key: "")
        var parts: [String] = []
        if let lectures { parts.append("AI Hub 上有 \(lectures.formatted()) 堂課") }
        if let documents { parts.append("\(documents.formatted()) 份筆記可搜尋") }
        return parts.isEmpty ? "連線成功" : "連線成功：" + parts.joined(separator: "、")
    }
}
