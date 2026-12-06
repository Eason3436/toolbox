import Foundation

enum RecordingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 全天錄音：每幾分鐘切一段，之後轉文字、摘要、合併成今日 Recap
    case allDay
    /// 課堂模式：即時轉文字＋即時翻譯，課後產生重點
    case lecture

    var id: String { rawValue }
    var title: String {
        switch self {
        case .allDay: "全天錄音"
        case .lecture: "課堂模式"
        }
    }
}

enum SegmentStatus: String, Codable, Sendable {
    /// 剛錄好，等待轉文字
    case recorded
    /// 轉好文字，等待摘要
    case transcribed
    /// 幾乎沒有人聲，略過
    case silent
    /// 已摘要
    case summarized
    /// 轉文字失敗
    case failed

    var label: String {
        switch self {
        case .recorded: "等待轉文字"
        case .transcribed: "等待摘要"
        case .silent: "安靜，略過"
        case .summarized: "已整理"
        case .failed: "轉文字失敗"
        }
    }
}

/// 全天錄音的一段（預設 5 分鐘）。
struct Segment: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var start: Date
    var end: Date
    /// 相對於 Recordings 資料夾的路徑；刪除音檔後為 nil
    var audioFile: String?
    /// 有人聲的秒數（粗估）
    var voicedSeconds: Double
    var status: SegmentStatus
    var transcript: String?
    /// AI 校正過的逐字稿（有的話摘要與追問都用這份）
    var correctedTranscript: String?
    /// 中英夾雜：中文、英文模型各辨識一次，依時間對齊（AI 合併後寫進 correctedTranscript）
    var aligned: [AlignedWindow]?
    var title: String?
    var points: [String] = []
    var todos: [String] = []
    var error: String?
    /// AI 已經評估過要不要送 Whisper 重新辨識
    var whisperChecked: Bool?
    /// 已經用 Groq Whisper 重新辨識
    var whisperImproved: Bool?
    /// Claude 透過同步伺服器寫回的摘要（Markdown）
    var claudeNotes: String?
    /// Claude 逐句校正的狀態（1.7.0 起）。校正結果一行對一行寫在 correctedTranscript
    var correction: CorrectionInfo?

    var duration: TimeInterval { end.timeIntervalSince(start) }
    var hasText: Bool { !(transcript ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// 最好的那份文字
    var bestTranscript: String? {
        guard let corrected = correctedTranscript else { return transcript }
        // Claude 逐句校正會把雜訊那行清成空行（為了一行對一行），給摘要、追問時拿掉
        guard correction != nil else { return corrected }
        return corrected.components(separatedBy: "\n").filter { !$0.isEmpty }.joined(separator: "\n")
    }
    /// 原始辨識一行一個片段（片段 ID＝行號）
    var rawLines: [String] { (transcript ?? "").components(separatedBy: "\n") }
    /// 原文的版本：原文一改，舊的校正就不算數
    var transcriptRevision: String { TranscriptCorrector.revision(rawLines.enumerated().map { (String($0.offset), $0.element) }) }
    /// 校正版跟目前的原文對得上（結構化校正才有逐行對應）
    var correctedLines: [String]? {
        guard let corrected = correctedTranscript, let info = correction, info.state == .done || info.previousDone == true,
              info.revision == transcriptRevision else { return nil }
        let lines = corrected.components(separatedBy: "\n")
        return lines.count == rawLines.count ? lines : nil
    }
}

// MARK: - AI 校正

enum CorrectionState: String, Codable, Sendable {
    /// 排著等 Claude 校正
    case queued
    /// 校正好了（版本對得上才有效）
    case done
    /// 失敗或取消：原文和上一次成功的版本都保留
    case failed
}

/// Claude 校正逐字稿的紀錄：哪個版本的原文、哪個模型、什麼時候、哪些片段要人工核對。
struct CorrectionInfo: Codable, Hashable, Sendable {
    var state: CorrectionState
    /// 校正結果對應的原文版本（state == .done 時才有意義）
    var revision: String?
    var model: String?
    var correctedAt: Date?
    var jobID: UUID?
    var error: String?
    /// 要人工核對的片段 ID（日常：行號；課堂：句子的 UUID）
    var reviewIDs: [String]?
    /// 上一次成功的結果（重新校正失敗時還在）
    var previousDone: Bool?
    /// 用第幾版校正規則（nil＝第 1 版：只改錯字、半形標點、標很多待核對）
    var rules: Int? = nil

    /// 是用舊規則校正的，可以重新校正
    var usesOldRules: Bool { (rules ?? 1) < TranscriptCorrector.rulesVersion }

    static func queued(after old: CorrectionInfo?) -> CorrectionInfo {
        var info = old ?? CorrectionInfo(state: .queued)
        info.state = .queued
        info.error = nil
        info.previousDone = old?.state == .done || old?.previousDone == true
        return info
    }
}

/// 一天的總整理。
struct DailyRecap: Codable, Hashable, Sendable {
    var title: String
    var overview: String
    var highlights: [String]
    var todos: [String]
    var generatedAt: Date
    /// 產生時用了幾段內容
    var sourceCount: Int
}

/// 課堂模式的一句（原文＋翻譯）。
struct LiveLine: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    /// 距離課堂開始的秒數
    var offset: TimeInterval
    var source: String
    var translation: String?
    /// Claude 校正後的文字（原文 source 不動）
    var corrected: String?
    /// Claude 不確定，要人工核對
    var review: Bool?
    /// 這句來自哪個音檔（AudioPart.file）；舊資料是 nil，用時間判斷
    var part: String?

    /// 校正版優先（校正版是空字串＝整句是雜訊，被清掉了）
    var text: String { corrected ?? source }
    /// 校正時整句被當成雜訊清掉
    var isCleared: Bool { corrected?.isEmpty == true }
}

struct LectureSummary: Codable, Hashable, Sendable {
    var title: String
    var overview: String
    var keyPoints: [String]
    var terms: [String]
    var todos: [String]
    var generatedAt: Date
    /// 老師說會考／講者特別強調的地方
    var examPoints: [String]? = nil
    /// 整理時有音檔轉文字失敗，內容不完整
    var incomplete: Bool? = nil
}

/// 一堂課的一個音檔。`file`（Recordings 裡的相對路徑）就是它穩定的 ID。
/// start／end 決定它在整堂課的位置：匯入的多個檔案依使用者排的順序首尾相接。
struct AudioPart: Codable, Hashable, Sendable {
    var file: String
    var start: Date
    var end: Date
    /// 匯入時的原始檔名
    var name: String?
    /// 下課後已經轉成文字（舊資料是 nil）
    var transcribed: Bool?
    /// 轉文字失敗的原因（重試時清掉）
    var error: String?

    var id: String { file }
    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

/// 一堂課。
struct Lecture: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var start: Date
    var end: Date?
    var sourceLocale: String
    var targetLanguage: String
    var audioParts: [AudioPart] = []
    var lines: [LiveLine] = []
    var summary: LectureSummary?
    var summaryError: String?
    /// 使用者自訂名稱
    var name: String?
    var subject: SchoolSubject?
    /// 下課後用錄音重新做中英夾雜辨識、AI 合併的逐字稿
    var refinedTranscript: String?
    /// 只錄音（中文課）：下課後才轉文字
    var recordOnly: Bool?
    /// 下課後已經轉過文字（不管有沒有內容）
    var transcribedAfterClass: Bool?
    /// 中英夾雜：對齊好的兩種辨識結果，等 AI 合併（秒數從上課開始算）
    var aligned: [AlignedWindow]?
    /// Gemini 整理的詳細課程筆記（HTML 片段）
    var richNotes: String?
    var richNotesError: String?
    /// AI 已經評估過哪些段落要送 Whisper
    var whisperChecked: Bool?
    /// 用 Groq Whisper 重新辨識了幾段（每段約 2 分鐘）
    var whisperBlocks: Int?
    /// Muse（或 Claude）透過同步寫回的課堂筆記（Markdown 或 HTML）
    var claudeNotes: String?
    /// 科目是照課表填的（下課後要讓 AI 確認是不是真的這堂課）
    var subjectFromTimetable: Bool?
    /// AI 已經確認過科目
    var subjectChecked: Bool?
    /// Claude 逐句校正的狀態（1.7.0 起）
    var correction: CorrectionInfo?

    /// 依時間排好的音檔
    var orderedParts: [AudioPart] { audioParts.sorted { $0.start < $1.start } }

    /// 某個音檔在整堂課的起點（秒）
    func base(of part: AudioPart) -> TimeInterval { part.start.timeIntervalSince(start) }

    /// 整堂課的累計時間對應到哪個音檔的第幾秒。落在兩段之間的空檔就給下一段的開頭。
    func locate(_ offset: TimeInterval) -> (index: Int, local: TimeInterval)? {
        let parts = orderedParts
        guard !parts.isEmpty else { return nil }
        for (index, part) in parts.enumerated() {
            let base = base(of: part)
            if offset < base { return (index, 0) }
            if offset < base + part.duration { return (index, offset - base) }
        }
        let last = parts.count - 1
        return (last, parts[last].duration)
    }

    /// 有一句以上校正過
    var hasCorrection: Bool { lines.contains { $0.corrected != nil } }

    /// 原文的版本（句子 ID＋原文）：原文一改，舊的校正就要重做
    var transcriptRevision: String { TranscriptCorrector.revision(lines.map { ($0.id.uuidString, $0.source) }) }

    /// 校正過的句子，原文沒變
    var correctionIsCurrent: Bool { correction?.state == .done && correction?.revision == transcriptRevision }

    /// 給筆記、摘要、追問用的逐字稿：有 Claude 逐句校正就用校正版，否則用舊的合併稿或原文
    var bestTranscript: String {
        if hasCorrection { return lines.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n") }
        return refinedTranscript ?? sourceText
    }

    /// 轉文字失敗的音檔
    var failedParts: [AudioPart] { orderedParts.filter { $0.error != nil } }

    var displayTitle: String {
        if let name, !name.isEmpty { return name }
        if let title = summary?.title, !title.isEmpty {
            if let subject, subject != .general, !title.contains(subject.title) { return "\(subject.title)｜\(title)" }
            return title
        }
        if let subject, subject != .general { return "\(subject.title)課 \(start.formatted(date: .omitted, time: .shortened))" }
        return "課堂 \(start.formatted(date: .omitted, time: .shortened))"
    }

    var sourceText: String { lines.map(\.source).joined(separator: "\n") }
    var needsSummary: Bool { end != nil && summary == nil && !lines.isEmpty && !needsTranscription }
    /// 只錄音的課，下課後還沒轉文字（失敗的音檔不算，等使用者按重試）
    var needsTranscription: Bool {
        recordOnly == true && end != nil && transcribedAfterClass != true && audioParts.contains { $0.transcribed != true && $0.error == nil }
    }
}

/// 一天的資料（存成一個 JSON 檔）。
struct DayRecord: Codable, Sendable {
    var dayKey: String
    var segments: [Segment] = []
    var lectures: [Lecture] = []
    var recap: DailyRecap?
    /// Claude 寫回的今日 Recap（Markdown）
    var claudeRecap: String?
    /// 有新內容，Recap 需要重新產生
    var recapDirty = false

    var date: Date { DayKey.date(from: dayKey) ?? .now }
    var spokenSegments: [Segment] { segments.filter { $0.status != .silent } }
}

enum DayKey {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func key(for date: Date) -> String { formatter.string(from: date) }
    static func date(from key: String) -> Date? { formatter.date(from: key) }
    static var today: String { key(for: .now) }
}

/// 排程：哪幾天的幾點到幾點錄音。
struct ScheduleRule: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String = "上班時間"
    var enabled = true
    var mode: RecordingMode = .allDay
    /// 1 = 星期日 … 7 = 星期六（Calendar.weekday）
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    /// 從午夜起算的分鐘
    var startMinute: Int = 9 * 60
    var endMinute: Int = 18 * 60

    var crossesMidnight: Bool { endMinute <= startMinute }

    static func timeText(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    var timeRangeText: String {
        "\(Self.timeText(startMinute))–\(Self.timeText(endMinute))\(crossesMidnight ? "（隔天）" : "")"
    }

    var weekdayText: String {
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        if weekdays.count == 7 { return "每天" }
        if weekdays == [2, 3, 4, 5, 6] { return "平日" }
        if weekdays == [1, 7] { return "週末" }
        return weekdays.sorted().map { "週" + names[$0 - 1] }.joined(separator: "、")
    }

    /// 如果 `date` 落在這條排程的時段內，回傳這個時段的結束時間。
    func windowEnd(containing date: Date, calendar: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        let dayStart = calendar.startOfDay(for: date)
        let minute = Int(date.timeIntervalSince(dayStart) / 60)
        let weekday = calendar.component(.weekday, from: date)
        if !crossesMidnight {
            if weekdays.contains(weekday), minute >= startMinute, minute < endMinute {
                return dayStart.addingTimeInterval(TimeInterval(endMinute * 60))
            }
            return nil
        }
        // 跨午夜：今天 start 之後，或昨天開始、今天 end 之前
        if weekdays.contains(weekday), minute >= startMinute {
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
            return tomorrow.addingTimeInterval(TimeInterval(endMinute * 60))
        }
        let yesterdayWeekday = weekday == 1 ? 7 : weekday - 1
        if weekdays.contains(yesterdayWeekday), minute < endMinute {
            return dayStart.addingTimeInterval(TimeInterval(endMinute * 60))
        }
        return nil
    }
}

enum RecapError: LocalizedError {
    case microphoneDenied
    case noInput
    case localeUnsupported(String)
    case speechUnavailable
    case modelUnavailable(String)
    case conversionFailed

    var errorDescription: String? {
        switch self {
        case .microphoneDenied: "沒有麥克風權限。請到「設定 → Recap」打開麥克風。"
        case .noInput: "找不到可用的麥克風。"
        case .localeUnsupported(let id): "這台裝置的語音辨識不支援「\(id)」。請到設定換一個語言。"
        case .speechUnavailable: "這台裝置不支援裝置端語音辨識。"
        case .modelUnavailable(let reason): reason
        case .conversionFailed: "音訊格式轉換失敗。"
        }
    }
}

/// 同一段時間（約 20 秒）裡，兩種語言模型各自聽到的內容。
struct AlignedWindow: Codable, Hashable, Sendable {
    /// 距離音檔開頭的秒數
    var offset: Double
    var primary: String
    var secondary: String
}
