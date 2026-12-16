import Foundation
import Observation

/// 「最近 N 分鐘重點」：錄音中點一下，把最近一段時間的內容馬上轉文字並摘要。
/// 再按一次時只送「上次之後新增的內容」加上次的重點，讓模型把新內容併進去，不會整段重新摘要。
/// 中文課只錄音、沒有即時字幕：按下時先把最近 N 分鐘的錄音切成幾小段、同時在裝置上轉文字，再送去摘要。
/// 這份快速逐字稿只用在這次的重點，下課後照常完整轉文字。
@MainActor
@Observable
final class QuickRecap {
    enum State: Equatable {
        case idle
        case working(String)
        case done
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var minutes = 15
    private(set) var digest: SegmentDigest?
    private(set) var transcript = ""
    private(set) var range: ClosedRange<Date>?
    /// 這次是接續上次（只送新增的內容）時的說明
    private(set) var note: String?

    /// 上次整理到哪裡：哪個來源（課堂 id 或全天）、課堂整理到第幾句、全天已整理過哪些段落
    private var lastSource: String?
    private var lastLineCount = 0
    private var lastSegmentIDs: Set<UUID> = []
    /// 中文課（只錄音）：上次快速轉文字轉到錄音的哪個時間
    private var lastAudioEnd: Date?
    private var lastRunAt: Date?

    private let store: RecapStore
    private let settings: AppSettings
    private let recorder: RecordingController

    init(store: RecapStore, settings: AppSettings, recorder: RecordingController) {
        self.store = store
        self.settings = settings
        self.recorder = recorder
    }

    func run(minutes: Int) async {
        let now = Date()
        let cutoff = now.addingTimeInterval(-Double(minutes) * 60)
        let lectureSession = recorder.isActive && recorder.mode == .lecture ? recorder.lecture : nil
        let source = lectureSession.map { "lecture-\($0.lecture.id.uuidString)" } ?? "allday"
        // 接續：同一個來源、同樣的時間範圍、上次整理還在這個範圍內、上次有成功的重點
        let previous: SegmentDigest? = {
            guard let digest, state == .done, lastSource == source, self.minutes == minutes,
                  let lastRunAt, lastRunAt >= cutoff else { return nil }
            return digest
        }()
        self.minutes = minutes
        note = nil
        if previous == nil {
            digest = nil
            transcript = ""
            range = cutoff...now
            lastLineCount = 0
            lastSegmentIDs = []
            lastAudioEnd = nil
        }
        guard ModelReadiness.current == .available else {
            state = .failed(ModelReadiness.current.message)
            return
        }
        do {
            // 只取還沒整理過的內容
            let newText: String
            if let session = lectureSession, !session.isLive {
                newText = try await recordedLectureText(session: session, since: previous == nil ? cutoff : (lastAudioEnd ?? cutoff))
            } else if let session = lectureSession {
                state = .working("整理課堂內容…")
                let start = session.lecture.start
                let lines = session.lecture.lines
                let fresh = previous == nil
                    ? lines.filter { start.addingTimeInterval($0.offset) >= cutoff }
                    : Array(lines.dropFirst(min(lastLineCount, lines.count)))
                newText = fresh.map(\.source).joined(separator: "\n")
                lastLineCount = lines.count
            } else {
                newText = try await allDayText(since: cutoff, skipping: previous == nil ? [] : lastSegmentIDs)
            }
            lastSource = source
            lastRunAt = now

            let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
            if let previous {
                range = (range?.lowerBound ?? cutoff)...now
                guard !trimmed.isEmpty else {
                    // 沒有新內容：沿用上次的重點，不再送給 AI
                    digest = previous
                    note = "上次之後沒有新的內容，沿用剛才的重點。"
                    state = .done
                    return
                }
                transcript += (transcript.isEmpty ? "" : "\n") + newText
                state = .working("\(AIConfig.engineName) 把新內容併進重點…")
                let isLecture = lectureSession != nil
                let mergeHeader = "先前已整理好的重點：\n\(Self.describe(previous))\n\n以下是之後新增的逐字稿。請把新內容併進去，輸出更新後的整份重點（保留先前仍然重要的內容，不要只寫新的部分）"
                    + (isLecture ? "；「老師提問」只寫這段新逐字稿裡的問題：" : "：")
                var updated = try await AIConfig.$light.withValue(true) {
                    try await Summarizer.digest(text: newText, header: mergeHeader, questions: isLecture)
                }
                // 之前的老師提問留著，新的接在後面
                updated.questions = previous.questions + updated.questions
                digest = updated
                note = "只送出上次之後新增的內容，併進原本的重點。"
                state = .done
                Haptics.success()
                return
            }

            transcript = newText
            guard !trimmed.isEmpty else {
                state = .failed("最近 \(minutes) 分鐘沒有辨識到說話的內容。")
                return
            }
            let header = lectureSession != nil
                ? "以下是課堂最近 \(minutes) 分鐘的逐字稿，請用繁體中文整理；老師若有向學生提問，也一併找出來並回答："
                : "以下是最近 \(minutes) 分鐘（\(cutoff.hm)–\(now.hm)）錄到的逐字稿："
            state = .working("\(AIConfig.engineName) 摘要中…")
            digest = try await AIConfig.$light.withValue(true) {
                let chunks = Summarizer.chunk(newText)
                var parts: [SegmentDigest] = []
                var lastError: Error?
                for piece in chunks {
                    do { parts.append(try await Summarizer.digest(text: piece, header: header, questions: lectureSession != nil)) } catch { lastError = error }
                }
                guard !parts.isEmpty else { throw lastError ?? RecapError.modelUnavailable("無法摘要") }
                return try await Summarizer.merge(parts, header: "以下是最近 \(minutes) 分鐘幾個部分的摘要，請合併：")
            }
            state = .done
            Haptics.success()
        } catch {
            // 失敗就從頭來，下次不接續
            lastSource = nil
            state = .failed(Summarizer.describe(error))
            Haptics.error()
        }
    }

    private static func describe(_ d: SegmentDigest) -> String {
        var lines = ["標題：\(d.title)", "重點："]
        lines += d.points.map { "- \($0)" }
        if !d.todos.isEmpty {
            lines.append("待辦：")
            lines += d.todos.map { "- \($0)" }
        }
        return lines.joined(separator: "\n")
    }

    /// 快速轉文字時每一小段多長：切短一點可以同時轉，15 分鐘大約三段一起跑
    private static let quickChunkSeconds: TimeInterval = 5 * 60
    /// 同時轉幾段
    private static let quickParallel = 3

    /// 中文課（只錄音）：先把錄到一半的音檔收起來，再把 `since` 之後的錄音切成幾小段、同時在裝置上轉文字。
    private func recordedLectureText(session: LectureSession, since: Date) async throws -> String {
        state = .working("存下目前的錄音…")
        recorder.flushCurrentSegment()
        // 收檔的通知是非同步回來的，等它把音檔加進這堂課
        try? await Task.sleep(for: .milliseconds(600))
        let lecture = session.lecture
        let parts = lecture.orderedParts.filter { $0.end > since.addingTimeInterval(1) }

        var chunks: [QuickChunk] = []
        for part in parts {
            let url = store.audioURL(part.file)
            var offset = max(0, since.timeIntervalSince(part.start))
            let total = part.duration
            if offset < 1, total <= Self.quickChunkSeconds + 30 {
                chunks.append(QuickChunk(url: url, offset: 0, length: total, at: part.start, whole: true))
                continue
            }
            while offset < total - 1 {
                var length = min(Self.quickChunkSeconds, total - offset)
                // 最後剩一點點就併進這一段，不要切出幾秒鐘的碎片
                if total - offset - length < 30 { length = total - offset }
                chunks.append(QuickChunk(url: url, offset: offset, length: length, at: part.start.addingTimeInterval(offset), whole: false))
                offset += length
            }
        }
        lastAudioEnd = parts.last?.end ?? lastAudioEnd ?? since
        guard !chunks.isEmpty else { return "" }

        let locale = lecture.sourceLocale
        let vocabulary = settings.recognitionVocabulary(subject: lecture.subject)
        var texts = [String?](repeating: nil, count: chunks.count)
        var firstError: (any Error)?
        var done = 0
        state = .working("快速轉文字中（0/\(chunks.count)）…")
        await withTaskGroup(of: QuickChunk.Result.self) { group in
            var next = 0
            while next < min(Self.quickParallel, chunks.count) {
                let index = next, chunk = chunks[index]
                group.addTask { await chunk.transcribe(index: index, locale: locale, vocabulary: vocabulary) }
                next += 1
            }
            while let result = await group.next() {
                texts[result.index] = result.text
                if let error = result.error, firstError == nil { firstError = error }
                done += 1
                state = .working("快速轉文字中（\(done)/\(chunks.count)）…")
                if next < chunks.count {
                    let index = next, chunk = chunks[index]
                    group.addTask { await chunk.transcribe(index: index, locale: locale, vocabulary: vocabulary) }
                    next += 1
                }
            }
        }
        // 全部失敗才算失敗；有幾段轉不出來就用轉得出來的
        if texts.allSatisfy({ $0 == nil }), let firstError { throw firstError }
        var pieces: [String] = []
        for (chunk, text) in zip(chunks, texts) {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            pieces.append("[\(chunk.at.hm)]\n\(text)")
        }
        return pieces.joined(separator: "\n")
    }

    /// 全天模式：先把錄到一半的段落存起來，沒轉文字的馬上轉。整理過的段落跳過。
    private func allDayText(since cutoff: Date, skipping done: Set<UUID>) async throws -> String {
        state = .working("存下目前的錄音…")
        recorder.flushCurrentSegment()
        try? await Task.sleep(for: .milliseconds(600))
        let keys = Set([DayKey.key(for: cutoff), DayKey.today])
        let segments = keys.flatMap { key in store.day(key).segments.map { (key, $0) } }
            .filter { $0.1.end >= cutoff && $0.1.status != .silent && !done.contains($0.1.id) }
            .sorted { $0.1.start < $1.1.start }
        var parts: [String] = []
        for (index, item) in segments.enumerated() {
            let (key, segment) = item
            var text = segment.bestTranscript
            if text == nil, segment.status == .recorded, let file = segment.audioFile {
                state = .working("轉文字中（\(index + 1)/\(segments.count)）…")
                let result = try await FileTranscriber.transcribe(url: store.audioURL(file), localeID: settings.transcriptionLocale, vocabulary: settings.recognitionVocabulary())
                text = result
                let empty = result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                store.updateSegment(segment.id, in: key) {
                    if $0.status == .recorded {
                        $0.transcript = result
                        $0.status = empty ? .silent : .transcribed
                    }
                }
            }
            lastSegmentIDs.insert(segment.id)
            if let text, !text.isEmpty { parts.append("[\(segment.start.hm)]\n\(text)") }
        }
        return parts.joined(separator: "\n")
    }
}

/// 中文課快速轉文字的一小段錄音：哪個檔案、從第幾秒開始、多長、對應的時間。
private struct QuickChunk: Sendable {
    var url: URL
    var offset: TimeInterval
    var length: TimeInterval
    var at: Date
    /// 整個檔案都要（不用切）
    var whole: Bool

    struct Result: Sendable {
        var index: Int
        var text: String?
        var error: (any Error)?
    }

    /// 切出這一段、在裝置上轉文字；暫存的切片用完就刪
    func transcribe(index: Int, locale: String, vocabulary: [String]) async -> Result {
        do {
            let file = whole ? url : try await AudioClipper.clip(url, from: offset, duration: length)
            defer { if !whole { try? FileManager.default.removeItem(at: file) } }
            let text = try await FileTranscriber.transcribe(url: file, localeID: locale, vocabulary: vocabulary)
            return Result(index: index, text: text)
        } catch {
            return Result(index: index, error: error)
        }
    }
}
