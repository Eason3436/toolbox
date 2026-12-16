import Foundation
import Observation
import UIKit

/// 背後處理：轉文字 → 每段摘要 → 課堂重點 → 今日 Recap。一次只做一件事。
@MainActor
@Observable
final class ProcessingQueue {
    private let store: RecapStore
    private let settings: AppSettings

    private(set) var isRunning = false
    private(set) var statusText: String?
    private(set) var readiness: ModelReadiness = .current
    private var task: Task<Void, Never>?
    /// 是否允許跑 AI 摘要（App 在前景、背景任務、或使用者按了「整理」）
    private var allowSummaries = false
    private var rerunRequested = false
    /// 正在被即時錄音寫入的那天，Recap 不要太頻繁重算
    private var lastRecapRun: [String: Date] = [:]
    /// 正在校正哪一段（Segment 或 Lecture 的 id）與進度（完成批次, 全部批次）
    private(set) var activeCorrection: UUID?
    private(set) var correctionProgress: (done: Int, total: Int)?
    private var correctionTask: Task<[String: CorrectedPiece], Error>?
    private var correctionCancelledByUser = false

    init(store: RecapStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
    }

    var pendingTranscriptions: Int {
        store.days.values.reduce(0) { $0 + $1.segments.filter { $0.status == .recorded }.count }
    }

    var pendingSummaries: Int {
        store.days.values.reduce(0) { total, day in
            total + day.segments.filter { $0.status == .transcribed }.count + day.lectures.filter(\.needsSummary).count
        }
    }

    var hasWork: Bool { pendingTranscriptions > 0 || pendingSummaries > 0 || store.days.values.contains { $0.recapDirty } }

    /// 叫醒佇列。`summaries` 為 true 時連摘要也做。
    func kick(summaries: Bool) {
        if summaries { allowSummaries = true }
        if isRunning { rerunRequested = true; return }
        isRunning = true
        task = Task { [weak self] in
            guard let self else { return }
            await self.runLoop()
        }
    }

    /// App 退到背景：不再開始新的摘要（轉文字照做，錄音中 App 會一直活著）。
    func enterBackground() {
        allowSummaries = false
    }

    /// 背景任務（接電源時）要用：跑完全部再回來。
    func runToCompletion() async {
        allowSummaries = true
        if isRunning, let task { await task.value }
        isRunning = true
        let t = Task { [weak self] in
            guard let self else { return }
            await self.runLoop()
        }
        task = t
        await t.value
    }

    func cancel() {
        task?.cancel()
    }

    /// 立即重新產生某天的 Recap（使用者按按鈕）。
    func regenerateRecap(_ key: String) {
        store.update(key) { $0.recapDirty = true }
        lastRecapRun[key] = nil
        kick(summaries: true)
    }

    func resummarizeLecture(_ id: UUID) {
        guard var lecture = store.lecture(id) else { return }
        lecture.summary = nil
        lecture.summaryError = nil
        lecture.richNotes = nil
        lecture.richNotesError = nil
        store.upsertLecture(lecture)
        kick(summaries: true)
    }

    // MARK: -

    private func runLoop() async {
        var background = UIBackgroundTaskIdentifier.invalid
        background = UIApplication.shared.beginBackgroundTask(withName: "RecapProcessing") {
            UIApplication.shared.endBackgroundTask(background)
        }
        defer {
            UIApplication.shared.endBackgroundTask(background)
            isRunning = false
            statusText = nil
        }
        repeat {
            rerunRequested = false
            await transcribeAll()
            await transcribeRecordedLectures()
            readiness = .current
            if allowSummaries, readiness == .available, !Task.isCancelled {
                await improveWithWhisper()
                await verifyTimetableSubjects()
            }
            // Claude 逐句校正：在摘要、筆記之前做，新的筆記才會用校正版
            if allowSummaries, !Task.isCancelled {
                await runCorrections()
            }
            if AIConfig.usesMuse {
                // 摘要、筆記、Recap 交給 Muse：段落直接標成整理完，等同步
                handOffSegmentsToMuse()
            } else if allowSummaries, readiness == .available, !Task.isCancelled {
                await summarizeSegments()
                await summarizeLectures()
                await buildRichNotes()
                await buildRecaps()
            }
        } while rerunRequested && !Task.isCancelled
        // 刪音檔前先記下錄音 ID，之後補傳到 AI Hub 還找得到
        AIHubSync.shared.rememberRecordingIDs()
        store.purgeAudio(olderThan: settings.audioRetentionDays)
        SiriIndex.refresh()
        if settings.canSync, !Task.isCancelled { await RecapSync.run() }
        // 轉錄、校正、筆記都整理完了：設定有開就同步到 AI Hub（失敗不影響本機資料）
        if !Task.isCancelled { await AIHubSync.shared.autoSync() }
    }

    private func transcribeAll() async {
        while !Task.isCancelled, let next = nextSegment(status: .recorded) {
            let (key, segment) = next
            guard let file = segment.audioFile else {
                store.updateSegment(segment.id, in: key) { $0.status = .failed; $0.error = "音檔不存在" }
                continue
            }
            statusText = "轉文字中（\(segment.start.formatted(date: .omitted, time: .shortened))）・還有 \(pendingTranscriptions) 段"
            do {
                let url = store.audioURL(file)
                let vocabulary = settings.recognitionVocabulary()
                var text: String
                var windows: [AlignedWindow]?
                if let secondary = settings.secondaryLocale(for: settings.transcriptionLocale) {
                    let mixed = try await FileTranscriber.transcribeMixed(url: url, primary: settings.transcriptionLocale, secondary: secondary, vocabulary: vocabulary)
                    text = mixed.text
                    windows = mixed.windows.isEmpty ? nil : mixed.windows
                } else {
                    text = try await FileTranscriber.transcribe(url: url, localeID: settings.transcriptionLocale, vocabulary: vocabulary)
                }
                let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                store.updateSegment(segment.id, in: key) {
                    $0.transcript = text
                    $0.aligned = windows
                    $0.correctedTranscript = nil
                    $0.correction = nil
                    $0.status = empty ? .silent : .transcribed
                    $0.error = nil
                }
                if settings.deleteAudioAfterTranscribe {
                    store.removeAudio(file)
                    store.updateSegment(segment.id, in: key) { $0.audioFile = nil }
                }
            } catch {
                appLog.error("轉文字失敗：\(error.localizedDescription)")
                store.updateSegment(segment.id, in: key) { $0.status = .failed; $0.error = error.localizedDescription }
                if error is RecapError { break } // 語言不支援等：先停，等使用者改設定
            }
        }
    }

    private func summarizeSegments() async {
        while !Task.isCancelled, allowSummaries, let next = nextSegment(status: .transcribed) {
            let (key, segment) = next
            statusText = "AI 摘要中・還有 \(pendingSummaries) 項"
            let label = segment.start.formatted(date: .omitted, time: .shortened)
            var text = segment.bestTranscript ?? ""
            // Claude 逐句校正接手的段落（成功或失敗）不再用舊的整段改寫
            let structured = segment.correction != nil || autoCorrect
            if !structured, segment.correctedTranscript == nil, let windows = segment.aligned, !windows.isEmpty {
                statusText = "AI 合併中英辨識・還有 \(pendingSummaries) 項"
                let names = Self.languageNames(settings.transcriptionLocale)
                if let merged = await Summarizer.mergeMixed(windows, primaryName: names.0, secondaryName: names.1, vocabulary: settings.recognitionVocabulary(), context: settings.highSchoolMode ? "使用者是台灣高中生，內容可能是上課或同學間的對話。" : "") {
                    text = merged
                    store.updateSegment(segment.id, in: key) { $0.correctedTranscript = merged }
                    LearningMemory.shared.learn(corrected: merged, original: segment.transcript ?? "", subject: nil)
                }
                statusText = "AI 摘要中・還有 \(pendingSummaries) 項"
            } else if !structured, settings.aiCorrection, segment.correctedTranscript == nil, let raw = segment.transcript {
                statusText = "AI 校正逐字稿・還有 \(pendingSummaries) 項"
                if let fixed = await Summarizer.correctTranscript(raw, vocabulary: settings.recognitionVocabulary(), context: settings.highSchoolMode ? "使用者是台灣高中生，內容可能是上課或同學間的對話。" : "") {
                    text = fixed
                    store.updateSegment(segment.id, in: key) { $0.correctedTranscript = fixed }
                    LearningMemory.shared.learn(corrected: fixed, original: raw, subject: nil)
                }
                statusText = "AI 摘要中・還有 \(pendingSummaries) 項"
            }
            do {
                let digest = try await Summarizer.summarizeSegment(text, timeLabel: label)
                store.updateSegment(segment.id, in: key) {
                    $0.title = digest.title
                    $0.points = digest.points
                    $0.todos = digest.todos
                    $0.status = .summarized
                    $0.error = nil
                }
                store.update(key) { $0.recapDirty = true }
            } catch is CancellationError {
                return
            } catch {
                let message = Summarizer.describe(error)
                appLog.error("摘要失敗：\(message)")
                // 用逐字稿開頭當標題，不要卡住整個佇列
                store.updateSegment(segment.id, in: key) {
                    $0.title = String(($0.transcript ?? "").prefix(16))
                    $0.points = []
                    $0.status = .summarized
                    $0.error = message
                }
                store.update(key) { $0.recapDirty = true }
            }
        }
    }

    private func summarizeLectures() async {
        let pending = store.allLectures.filter { $0.needsSummary && $0.correction?.state != .queued }
        for lecture in pending {
            guard !Task.isCancelled, allowSummaries else { return }
            statusText = "整理課堂重點：\(lecture.displayTitle)"
            // Claude 逐句校正接手的課：不再做舊的整份合併改寫
            let structured = lecture.correction != nil || lecture.hasCorrection || autoCorrect
            let languageName = Locale(identifier: "zh-Hant-TW").localizedString(forIdentifier: lecture.sourceLocale) ?? lecture.sourceLocale
            var updated = lecture
            // 只錄音的課：下課後已經用中、英兩種模型轉好，這裡只要 AI 合併／校正
            if !structured, updated.refinedTranscript == nil, updated.recordOnly == true {
                statusText = "AI 校正逐字稿：\(lecture.displayTitle)"
                let vocabulary = settings.recognitionVocabulary(subject: lecture.subject)
                let context = "這是台灣高中\(lecture.subject.map { $0 == .general ? "" : "「\($0.title)」" } ?? "")課的錄音，老師上課常中英夾雜。"
                var refined: String?
                if let windows = lecture.aligned, !windows.isEmpty {
                    let names = Self.languageNames(lecture.sourceLocale)
                    refined = await Summarizer.mergeMixed(windows, primaryName: names.0, secondaryName: names.1, vocabulary: vocabulary, context: context)
                } else if settings.aiCorrection {
                    refined = await Summarizer.correctTranscript(lecture.sourceText, vocabulary: vocabulary, context: context)
                }
                if let refined {
                    LearningMemory.shared.learn(corrected: refined, original: lecture.sourceText, subject: lecture.subject)
                    updated.refinedTranscript = refined
                    if var latest = store.lecture(lecture.id) {
                        latest.refinedTranscript = refined
                        latest.aligned = nil
                        store.upsertLecture(latest)
                    }
                }
                statusText = "整理課堂重點：\(lecture.displayTitle)"
            }
            // 中英夾雜：下課後用錄音重新辨識一次，AI 合併成更準的逐字稿
            if !structured, updated.refinedTranscript == nil, updated.recordOnly != true, let secondary = settings.secondaryLocale(for: lecture.sourceLocale), !lecture.audioParts.isEmpty {
                statusText = "重新辨識中英夾雜：\(lecture.displayTitle)"
                if let refined = await refineLecture(lecture, secondary: secondary) {
                    updated.refinedTranscript = refined
                    if var latest = store.lecture(lecture.id) {
                        latest.refinedTranscript = refined
                        store.upsertLecture(latest)
                    }
                }
                statusText = "整理課堂重點：\(lecture.displayTitle)"
            }
            do {
                let memory = LearningMemory.previousLectureContext(for: lecture, in: store)
                let text = lecture.hasCorrection ? lecture.bestTranscript : (updated.refinedTranscript ?? lecture.sourceText)
                let output = try await Summarizer.summarizeLecture(sourceText: text, languageName: languageName, subject: lecture.subject, memory: memory)
                updated.summary = LectureSummary(title: output.title, overview: output.overview, keyPoints: output.keyPoints, terms: output.terms, todos: output.todos, generatedAt: .now,
                                                 examPoints: output.examPoints, incomplete: lecture.failedParts.isEmpty ? nil : true)
                // 沒選科目：用 AI 判斷的
                if updated.subject == nil || updated.subject == .general, let guess = output.subject {
                    updated.subject = guess
                }
                LearningMemory.shared.learn(fromTerms: output.terms, subject: updated.subject)
                updated.summaryError = nil
            } catch is CancellationError {
                return
            } catch {
                updated.summaryError = Summarizer.describe(error)
                updated.summary = LectureSummary(title: "", overview: "", keyPoints: [], terms: [], todos: [], generatedAt: .now)
            }
            // 重新取一次，避免覆蓋錄音中途更新的內容
            if var latest = store.lecture(lecture.id) {
                latest.summary = updated.summary
                latest.summaryError = updated.summaryError
                latest.subject = updated.subject
                store.upsertLecture(latest)
            }
        }
    }

    /// 選了 Gemini 或 Claude：每堂整理好的課再做一份詳細筆記。
    private func buildRichNotes() async {
        guard AIConfig.usesCloud else { return }
        let pending = store.allLectures.filter { $0.end != nil && $0.summary != nil && $0.richNotes == nil && $0.richNotesError == nil && !$0.lines.isEmpty }
        for lecture in pending {
            guard !Task.isCancelled, allowSummaries else { return }
            statusText = "\(AIConfig.engineName) 製作課程筆記：\(lecture.displayTitle)"
            let transcript = lecture.hasCorrection
                ? lecture.lines.filter { !$0.text.isEmpty }.map { "[\($0.offset.clockText)] \($0.text)" }.joined(separator: "\n")
                : (lecture.refinedTranscript ?? lecture.lines.map { "[\($0.offset.clockText)] \($0.source)" }.joined(separator: "\n"))
            var notes: String?
            var failure: String?
            do {
                notes = try await RichNotes.generate(lecture: lecture, transcript: transcript, memory: LearningMemory.previousLectureContext(for: lecture, in: store))
            } catch is CancellationError {
                return
            } catch {
                failure = error.localizedDescription
                appLog.error("課程筆記失敗：\(error.localizedDescription)")
            }
            if var latest = store.lecture(lecture.id) {
                latest.richNotes = notes
                latest.richNotesError = failure
                store.upsertLecture(latest)
            }
        }
    }

    /// 重新產生某堂課的詳細筆記。
    func regenerateRichNotes(_ id: UUID) {
        guard var lecture = store.lecture(id) else { return }
        lecture.richNotes = nil
        lecture.richNotesError = nil
        store.upsertLecture(lecture)
        kick(summaries: true)
    }

    private func refineLecture(_ lecture: Lecture, secondary: String) async -> String? {
        let vocabulary = settings.recognitionVocabulary(subject: lecture.subject)
        let names = Self.languageNames(lecture.sourceLocale)
        var parts: [String] = []
        for part in lecture.audioParts.sorted(by: { $0.start < $1.start }) {
            guard !Task.isCancelled else { return nil }
            let url = store.audioURL(part.file)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            do {
                let mixed = try await FileTranscriber.transcribeMixed(url: url, primary: lecture.sourceLocale, secondary: secondary, vocabulary: vocabulary)
                let context = "這是台灣高中\(lecture.subject.map { $0 == .general ? "" : "「\($0.title)」" } ?? "")課的錄音，老師上課常中英夾雜。"
                let merged = await Summarizer.mergeMixed(mixed.windows, primaryName: names.0, secondaryName: names.1, vocabulary: vocabulary, context: context)
                if let merged { LearningMemory.shared.learn(corrected: merged, original: mixed.text, subject: lecture.subject) }
                if let text = merged ?? (mixed.text.isEmpty ? nil : mixed.text) { parts.append(text) }
            } catch {
                appLog.info("課堂重新辨識失敗：\(error.localizedDescription)")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// 只錄音的課（中文課、匯入的錄音）：下課後一個音檔一個音檔轉成文字（不需要 AI，背景也能做）。
    /// 每個音檔轉好就存，失敗的記下原因、其他音檔照做；重試只重做失敗的那個，不會重複加句子。
    private func transcribeRecordedLectures() async {
        let pending = store.allLectures.filter(\.needsTranscription)
        for lecture in pending {
            guard !Task.isCancelled else { return }
            let vocabulary = settings.recognitionVocabulary(subject: lecture.subject)
            let secondary = settings.secondaryLocale(for: lecture.sourceLocale)
            let parts = lecture.orderedParts
            for (index, part) in parts.enumerated() where part.transcribed != true && part.error == nil {
                guard !Task.isCancelled else { return }
                statusText = parts.count > 1 ? "課堂轉文字：\(lecture.displayTitle)（第 \(index + 1)／\(parts.count) 個檔案）" : "課堂轉文字：\(lecture.displayTitle)"
                let url = store.audioURL(part.file)
                let base = lecture.base(of: part)
                var lines: [LiveLine] = []
                var windows: [AlignedWindow] = []
                var failure: String?
                if FileManager.default.fileExists(atPath: url.path) {
                    do {
                        let first = try await FileTranscriber.transcribeTimed(url: url, localeID: lecture.sourceLocale, vocabulary: vocabulary)
                        lines = first.map { LiveLine(offset: base + $0.0, source: $0.1, translation: "", part: part.file) }
                        if let secondary, !first.isEmpty,
                           let second = try? await FileTranscriber.transcribeTimed(url: url, localeID: secondary, vocabulary: vocabulary) {
                            windows = FileTranscriber.align(first, second).map {
                                AlignedWindow(offset: base + $0.offset, primary: $0.primary, secondary: $0.secondary)
                            }
                        }
                    } catch {
                        if Task.isCancelled { return }
                        appLog.error("課堂轉文字失敗：\(error.localizedDescription)")
                        failure = error.localizedDescription
                    }
                } else {
                    failure = "找不到音檔"
                }
                guard var latest = store.lecture(lecture.id),
                      let i = latest.audioParts.firstIndex(where: { $0.file == part.file }) else { break }
                if let failure {
                    latest.audioParts[i].error = failure
                } else {
                    let end = base + part.duration
                    latest.lines.removeAll { $0.part == part.file }
                    latest.lines += lines
                    latest.lines.sort { $0.offset < $1.offset }
                    var all = (latest.aligned ?? []).filter { !($0.offset >= base && $0.offset < end) }
                    all += windows
                    latest.aligned = all.isEmpty ? nil : all.sorted { $0.offset < $1.offset }
                    latest.audioParts[i].transcribed = true
                    latest.audioParts[i].error = nil
                }
                store.upsertLecture(latest)
            }
            guard !Task.isCancelled, var latest = store.lecture(lecture.id) else { continue }
            latest.transcribedAfterClass = true
            if latest.failedParts.isEmpty, latest.summary?.incomplete == true {
                // 之前缺檔案做的筆記：補齊後重新整理（完整的筆記不會被自動覆蓋）
                latest.summary = nil
                latest.summaryError = nil
                latest.richNotes = nil
                latest.richNotesError = nil
                if latest.correction != nil, autoCorrect { latest.correction = .queued(after: latest.correction) }
            }
            store.upsertLecture(latest)
        }
    }

    /// 重試某個轉文字失敗的音檔
    func retryPart(lecture id: UUID, file: String) {
        guard var lecture = store.lecture(id), let i = lecture.audioParts.firstIndex(where: { $0.file == file }) else { return }
        lecture.audioParts[i].error = nil
        lecture.audioParts[i].transcribed = nil
        lecture.transcribedAfterClass = false
        store.upsertLecture(lecture)
        kick(summaries: true)
    }

    /// (主要語言名, 第二語言名)
    static func languageNames(_ primary: String) -> (String, String) {
        primary.hasPrefix("en") ? ("英文", "中文") : ("中文", "英文")
    }

    private func buildRecaps() async {
        for key in store.dayKeys {
            guard !Task.isCancelled, allowSummaries else { return }
            let record = store.day(key)
            guard record.recapDirty else { continue }
            // 還有這天的段落沒整理完，就先不做
            if record.segments.contains(where: { $0.status == .recorded || $0.status == .transcribed }) { continue }
            // 今天：最多 10 分鐘重算一次
            if let last = lastRecapRun[key], Date().timeIntervalSince(last) < 600 { continue }
            let entries: [Summarizer.Entry] = record.segments
                .filter { $0.status == .summarized && !($0.title ?? "").isEmpty }
                .map { Summarizer.Entry(time: $0.start, title: $0.title ?? "", points: $0.points, todos: $0.todos, isLecture: false) }
            // 課堂內容只放在課堂頁，不進今日 Recap
            guard !entries.isEmpty else {
                store.update(key) { $0.recapDirty = false; $0.recap = nil }
                continue
            }
            statusText = "產生 \(key) 的 Recap"
            lastRecapRun[key] = .now
            let dayLabel = record.date.formatted(.dateTime.month().day().weekday(.wide))
            do {
                let output = try await Summarizer.dailyRecap(entries: entries, dayLabel: dayLabel)
                store.update(key) {
                    $0.recap = DailyRecap(title: output.title, overview: output.overview, highlights: output.highlights, todos: output.todos, generatedAt: .now, sourceCount: entries.count)
                    $0.recapDirty = false
                }
            } catch is CancellationError {
                return
            } catch {
                appLog.error("Recap 失敗：\(Summarizer.describe(error))")
                statusText = "Recap 失敗：\(Summarizer.describe(error))"
            }
        }
    }

    // MARK: - Claude 逐句校正

    /// 自動校正：用 Claude、設定開著、使用者同意過
    var autoCorrect: Bool { AIConfig.usesClaude && settings.aiCorrection && CorrectionConsent.accepted }

    /// 使用者在更多選單按「AI 校正逐字稿」：直接用已經有的原文，不重新辨識
    func requestCorrection(lecture id: UUID) {
        guard var lecture = store.lecture(id) else { return }
        lecture.correction = .queued(after: lecture.correction)
        store.upsertLecture(lecture)
        kick(summaries: true)
    }

    func requestCorrection(segment id: UUID, dayKey: String) {
        store.updateSegment(id, in: dayKey) { $0.correction = .queued(after: $0.correction) }
        kick(summaries: true)
    }

    /// 取消正在跑或排著的校正：原文和上一次成功的版本都留著，可以再試
    func cancelCorrection(_ id: UUID) {
        if activeCorrection == id {
            correctionCancelledByUser = true
            correctionTask?.cancel()
            return
        }
        if var lecture = store.lecture(id), lecture.correction?.state == .queued {
            lecture.correction?.state = .failed
            lecture.correction?.error = "已取消"
            store.upsertLecture(lecture)
            return
        }
        for key in store.dayKeys where store.day(key).segments.contains(where: { $0.id == id && $0.correction?.state == .queued }) {
            store.updateSegment(id, in: key) { $0.correction?.state = .failed; $0.correction?.error = "已取消" }
        }
    }

    private func runCorrections() async {
        // 日常：舊的先做。同一輪每段最多做一次，避免結果作廢時一直重來
        var attempted = Set<UUID>()
        while !Task.isCancelled, allowSummaries, let next = nextSegmentToCorrect(skipping: attempted) {
            attempted.insert(next.1.id)
            await correctSegment(next.1, in: next.0)
        }
        let lectures = store.allLectures.reversed().filter { lecture in
            if lecture.correction?.state == .queued { return true }
            return autoCorrect && lecture.end != nil && !lecture.needsTranscription && !lecture.lines.isEmpty
                && lecture.correction == nil && lecture.summary == nil && lecture.claudeNotes == nil
        }
        for lecture in lectures {
            guard !Task.isCancelled, allowSummaries else { return }
            await correctLecture(lecture)
        }
    }

    private func nextSegmentToCorrect(skipping attempted: Set<UUID>) -> (String, Segment)? {
        for key in store.dayKeys.reversed() {
            if let segment = store.day(key).segments.first(where: { segment in
                if attempted.contains(segment.id) { return false }
                if segment.correction?.state == .queued { return true }
                return autoCorrect && segment.status == .transcribed && segment.hasText
                    && segment.correction == nil && segment.correctedTranscript == nil
            }) {
                return (key, segment)
            }
        }
        return nil
    }

    private static let dailyContext = "這是使用者（台灣高中生）隨身錄下的日常錄音，可能是上課、聊天或旁人的對話。"

    private func correctSegment(_ segment: Segment, in key: String) async {
        let revision = segment.transcriptRevision
        let units = segment.rawLines.enumerated().map { CorrectionUnit(id: String($0.offset), text: $0.element) }
        let reference = segment.aligned.map { $0.map(\.secondary).joined(separator: " ") }
        statusText = "Claude 校正逐字稿（\(segment.start.hm)）"
        let outcome = await runCorrection(id: segment.id, units: units, context: settings.highSchoolMode ? Self.dailyContext : "",
                                          vocabulary: settings.recognitionVocabulary(), reference: reference,
                                          cacheKey: "\(segment.id.uuidString)-\(revision)-r\(TranscriptCorrector.rulesVersion)")
        guard let latest = store.day(key).segments.first(where: { $0.id == segment.id }) else { return }
        switch outcome {
        case .success(let pieces):
            // 校正途中原文改了（重新轉文字、Whisper）：這份結果作廢，不覆蓋新資料
            guard latest.transcriptRevision == revision else { return }
            let corrected = units.map { pieces[$0.id]?.text ?? $0.text }.joined(separator: "\n")
            let review = units.filter { pieces[$0.id]?.review == true }.map(\.id)
            store.updateSegment(segment.id, in: key) {
                $0.correctedTranscript = corrected
                $0.correction = CorrectionInfo(state: .done, revision: revision, model: ClaudeClient.model, correctedAt: .now,
                                               jobID: UUID(), reviewIDs: review.isEmpty ? nil : review,
                                               rules: TranscriptCorrector.rulesVersion)
            }
            LearningMemory.shared.learn(corrected: corrected, original: segment.transcript ?? "", subject: nil)
        case .failure(let message):
            store.updateSegment(segment.id, in: key) {
                var info = CorrectionInfo.queued(after: $0.correction)
                info.state = .failed
                info.error = message
                $0.correction = info
            }
        case .interrupted:
            break
        }
    }

    private func correctLecture(_ lecture: Lecture) async {
        let revision = lecture.transcriptRevision
        let windows = lecture.aligned ?? []
        var units: [CorrectionUnit] = []
        var usedWindow: Double?
        for line in lecture.lines {
            var hint: String?
            // 中英夾雜：每個 20 秒時間窗的第二語言結果附在那段的第一句
            if let window = windows.last(where: { $0.offset <= line.offset }), line.offset < window.offset + 20, usedWindow != window.offset {
                hint = window.secondary
                usedWindow = window.offset
            }
            units.append(CorrectionUnit(id: line.id.uuidString, text: line.source, hint: hint))
        }
        let subject = lecture.subject.map { $0 == .general ? "" : "「\($0.title)」" } ?? ""
        var context = lecture.subject?.isSeminar == true ? "這是一場講座的錄音，講者可能中英夾雜。" : "這是台灣高中\(subject)課的錄音，老師上課常中英夾雜。"
        if lecture.sourceLocale.hasPrefix("en") { context += "這堂課用英文授課，英文句子照英文校正，不要翻成中文。" }
        if let name = lecture.name, !name.isEmpty { context += "課名：\(name)。" }
        statusText = "Claude 校正逐字稿：\(lecture.displayTitle)"
        let outcome = await runCorrection(id: lecture.id, units: units, context: context,
                                          vocabulary: settings.recognitionVocabulary(subject: lecture.subject), reference: nil,
                                          cacheKey: "\(lecture.id.uuidString)-\(revision)-r\(TranscriptCorrector.rulesVersion)")
        guard var latest = store.lecture(lecture.id) else { return }
        switch outcome {
        case .success(let pieces):
            guard latest.transcriptRevision == revision else { return }
            var review: [String] = []
            for i in latest.lines.indices {
                guard let piece = pieces[latest.lines[i].id.uuidString] else { continue }
                latest.lines[i].corrected = piece.text
                latest.lines[i].review = piece.review ? true : nil
                if piece.review { review.append(latest.lines[i].id.uuidString) }
            }
            latest.correction = CorrectionInfo(state: .done, revision: revision, model: ClaudeClient.model, correctedAt: .now,
                                               jobID: UUID(), reviewIDs: review.isEmpty ? nil : review,
                                               rules: TranscriptCorrector.rulesVersion)
            store.upsertLecture(latest)
            LearningMemory.shared.learn(corrected: latest.bestTranscript, original: latest.sourceText, subject: latest.subject)
        case .failure(let message):
            var info = CorrectionInfo.queued(after: latest.correction)
            info.state = .failed
            info.error = message
            latest.correction = info
            store.upsertLecture(latest)
        case .interrupted:
            break
        }
    }

    private enum CorrectionOutcome {
        case success([String: CorrectedPiece])
        case failure(String)
        /// 整個佇列被系統停下（不是使用者取消）：保持原狀，下次再做
        case interrupted
    }

    private func runCorrection(id: UUID, units: [CorrectionUnit], context: String, vocabulary: [String], reference: String?, cacheKey: String) async -> CorrectionOutcome {
        guard AIConfig.usesClaude else { return .failure(CorrectionError.notClaude.localizedDescription) }
        activeCorrection = id
        correctionProgress = nil
        correctionCancelledByUser = false
        defer {
            activeCorrection = nil
            correctionProgress = nil
            correctionTask = nil
        }
        let job = Task { () throws -> [String: CorrectedPiece] in
            try await TranscriptCorrector.correct(units: units, context: context, vocabulary: vocabulary, reference: reference, cacheKey: cacheKey) { done, total in
                await MainActor.run { [weak self] in
                    guard let self, self.activeCorrection == id else { return }
                    self.correctionProgress = (done, total)
                }
            }
        }
        correctionTask = job
        do {
            let pieces = try await withTaskCancellationHandler {
                try await job.value
            } onCancel: {
                job.cancel()
            }
            TranscriptCorrector.clearCache(key: cacheKey)
            return .success(pieces)
        } catch {
            if correctionCancelledByUser { return .failure("已取消") }
            if Task.isCancelled { return .interrupted }
            appLog.error("校正失敗：\(error.localizedDescription)")
            return .failure(Summarizer.describe(error))
        }
    }

    // MARK: - Muse

    private func handOffSegmentsToMuse() {
        while let next = nextSegment(status: .transcribed) {
            store.updateSegment(next.1.id, in: next.0) { $0.status = .summarized }
        }
    }

    // MARK: - 課表科目確認

    /// 科目照課表填的課：下課後讓 AI（小任務，裝置上就能做）看逐字稿確認是不是真的這堂課，調課、代課時自動改正。
    private func verifyTimetableSubjects() async {
        let pending = store.allLectures.filter { $0.subjectFromTimetable == true && $0.subjectChecked != true && $0.end != nil && !$0.lines.isEmpty }
        for lecture in pending {
            guard !Task.isCancelled else { return }
            statusText = "確認科目：\(lecture.displayTitle)"
            let planned = lecture.subject ?? .general
            let plannedName = lecture.name ?? planned.title
            // 取開頭、中間、結尾各一段，裝置上的模型也看得完
            let lines = lecture.lines.map(\.source)
            let picks = [lines.prefix(8), lines.dropFirst(lines.count / 2).prefix(8), lines.suffix(8)].map { $0.joined() }
            let sample = String(picks.joined(separator: "\n…\n").prefix(1_200))
            let instructions = """
            你是台灣高中的助教。課表上這節是「\(plannedName)」課，但老師有時會調課、代課。
            請看逐字稿片段判斷這節實際上是哪一科，只回答一個詞：
            國文、英文、數學、物理、化學、生物、地球科學、歷史、地理、公民與社會、講座、其他。
            如果跟課表一樣，或看不出來，就回答「同課表」。
            """
            var corrected: SchoolSubject?
            if let reply = try? await Summarizer.respondText(instructions: instructions, prompt: sample) {
                let answer = reply.trimmingCharacters(in: .whitespacesAndNewlines)
                if !answer.contains("同課表"), let guess = SchoolSubject.match(answer), guess != planned {
                    corrected = guess
                }
            }
            guard var latest = store.lecture(lecture.id) else { continue }
            latest.subjectChecked = true
            if let corrected {
                appLog.info("課表是 \(plannedName)，AI 判斷實際是 \(corrected.title)")
                latest.subject = corrected
                latest.name = nil
            }
            store.upsertLecture(latest)
        }
    }

    // MARK: - Groq Whisper 補強

    private struct WhisperCandidate {
        var dayKey: String?
        var segmentID: UUID?
        var lectureID: UUID?
        var file: String
        /// 音檔內的起點與長度（秒）
        var clipStart: TimeInterval
        var clipLength: TimeInterval
        /// 課堂：這段在課堂裡的起點（秒）
        var lectureOffset: TimeInterval
        var excerpt: String
        var locale: String
        var subject: SchoolSubject?
        var score = 0
    }

    /// AI 先評估哪些段落轉得不好、內容又複雜，只把這些送到 Groq Whisper 重新辨識，每天不超過設定的分鐘數。
    private func improveWithWhisper() async {
        guard settings.canUseWhisper, !Task.isCancelled else { return }
        var candidates: [WhisperCandidate] = []
        for key in store.dayKeys.prefix(3) {
            for segment in store.day(key).segments where segment.status == .transcribed && segment.whisperChecked != true && segment.hasText {
                guard let file = segment.audioFile, FileManager.default.fileExists(atPath: store.audioURL(file).path) else { continue }
                candidates.append(WhisperCandidate(dayKey: key, segmentID: segment.id, file: file, clipStart: 0, clipLength: segment.duration,
                                                   lectureOffset: 0, excerpt: segment.transcript ?? "", locale: settings.transcriptionLocale))
            }
        }
        let lectures = store.allLectures.filter { $0.needsSummary && $0.recordOnly == true && $0.refinedTranscript == nil && $0.whisperChecked != true && $0.transcribedAfterClass == true }
        for lecture in lectures {
            for part in lecture.audioParts {
                guard FileManager.default.fileExists(atPath: store.audioURL(part.file).path) else { continue }
                let base = part.start.timeIntervalSince(lecture.start)
                let length = part.end.timeIntervalSince(part.start)
                // 每 2 分鐘切一塊
                var blockStart: TimeInterval = 0
                while blockStart < length {
                    let blockLength = min(120, length - blockStart)
                    let lines = lecture.lines.filter { $0.offset >= base + blockStart && $0.offset < base + blockStart + blockLength }
                    let text = lines.map(\.source).joined(separator: "")
                    if !text.isEmpty, blockLength >= 10 {
                        candidates.append(WhisperCandidate(lectureID: lecture.id, file: part.file, clipStart: blockStart, clipLength: blockLength,
                                                           lectureOffset: base + blockStart, excerpt: text, locale: lecture.sourceLocale, subject: lecture.subject))
                    }
                    blockStart += 120
                }
            }
        }
        guard !candidates.isEmpty else { return }

        statusText = "AI 檢查逐字稿品質・\(candidates.count) 段"
        let scores = await Summarizer.rateForWhisper(candidates.map(\.excerpt))
        guard !Task.isCancelled else { return }
        for i in candidates.indices { candidates[i].score = scores[i] }
        // 評估過就做記號，之後不再重複評估
        for c in candidates {
            if let key = c.dayKey, let id = c.segmentID { store.updateSegment(id, in: key) { $0.whisperChecked = true } }
        }
        for id in Set(candidates.compactMap(\.lectureID)) {
            if var latest = store.lecture(id) { latest.whisperChecked = true; store.upsertLecture(latest) }
        }

        let picked = candidates.filter { $0.score >= 6 }.sorted { $0.score > $1.score }
        var improvedBlocks: [UUID: Int] = [:]
        for c in picked {
            guard !Task.isCancelled else { break }
            let remaining = WhisperBudget.remaining(limitMinutes: settings.whisperDailyMinutes)
            guard WhisperBudget.cost(of: c.clipLength) <= remaining else { continue }
            statusText = "Whisper 重新辨識中・今天剩 \(Int(remaining / 60)) 分鐘額度"
            var clip: URL?
            do {
                let source = store.audioURL(c.file)
                let url: URL
                if c.lectureID == nil {
                    url = source
                } else {
                    let made = try await AudioClipper.clip(source, from: c.clipStart, duration: c.clipLength)
                    clip = made
                    url = made
                }
                let terms = settings.recognitionVocabulary(subject: c.subject).prefix(40).joined(separator: "、")
                let prompt = String("以下是台灣的繁體中文錄音，可能中英夾雜，英文術語保留英文。\(terms)".prefix(400))
                let language = c.locale.hasPrefix("en") ? "en" : (c.locale.hasPrefix("zh") ? "zh" : nil)
                let result = try await GroqWhisper.transcribe(url: url, language: language, prompt: prompt, model: settings.whisperModel, apiKey: settings.groqAPIKey)
                WhisperBudget.spend(c.clipLength)
                if let clip { try? FileManager.default.removeItem(at: clip) }
                let text = result.map(\.1).joined(separator: c.locale.hasPrefix("en") ? " " : "")
                guard !text.isEmpty else { continue }
                if let key = c.dayKey, let id = c.segmentID {
                    store.updateSegment(id, in: key) {
                        $0.transcript = text
                        $0.aligned = nil
                        $0.correctedTranscript = nil
                        $0.correction = nil
                        $0.whisperImproved = true
                    }
                } else if let id = c.lectureID, var latest = store.lecture(id) {
                    let end = c.lectureOffset + c.clipLength
                    latest.lines.removeAll { $0.offset >= c.lectureOffset && $0.offset < end }
                    latest.lines += result.map { LiveLine(offset: c.lectureOffset + min($0.0, c.clipLength - 0.1), source: $0.1, translation: "", part: c.file) }
                    latest.lines.sort { $0.offset < $1.offset }
                    if var windows = latest.aligned {
                        windows.removeAll { $0.offset >= c.lectureOffset && $0.offset < end }
                        // Whisper 已經處理好中英夾雜，兩欄都放同一份
                        windows.append(AlignedWindow(offset: c.lectureOffset, primary: text, secondary: text))
                        latest.aligned = windows.sorted { $0.offset < $1.offset }
                    }
                    improvedBlocks[id, default: 0] += 1
                    latest.whisperBlocks = (latest.whisperBlocks ?? 0) + 1
                    store.upsertLecture(latest)
                }
            } catch WhisperError.quota {
                WhisperBudget.exhaust(limitMinutes: settings.whisperDailyMinutes)
                if let clip { try? FileManager.default.removeItem(at: clip) }
                break
            } catch WhisperError.badKey {
                if let clip { try? FileManager.default.removeItem(at: clip) }
                appLog.error("Groq Key 無效")
                break
            } catch {
                if let clip { try? FileManager.default.removeItem(at: clip) }
                appLog.info("Whisper 重新辨識失敗：\(error.localizedDescription)")
            }
        }
        if !improvedBlocks.isEmpty { appLog.info("Whisper 補強了 \(improvedBlocks.values.reduce(0, +)) 段課堂錄音") }
    }

    /// 最舊的待處理段落（舊的先做，今天的也照時間順序）。
    private func nextSegment(status: SegmentStatus) -> (String, Segment)? {
        for key in store.dayKeys.reversed() {
            if let segment = store.day(key).segments.first(where: { $0.status == status }) {
                return (key, segment)
            }
        }
        return nil
    }
}
