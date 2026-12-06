import AVFoundation
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// 選好、還沒匯入的一個檔案。挑選器給的檔案先搬到自己的暫存區，按「匯入」前不建立任何資料。
struct StagedAudio: Identifiable, Hashable {
    let id = UUID()
    /// 暫存區裡的副本
    let url: URL
    /// 原始檔名（同名的不同檔案各有自己的 id）
    let name: String
    let size: Int64
    let duration: TimeInterval
    let date: Date?
    /// 大小＋開頭 1 MB 的雜湊，用來提醒重複的檔案
    let fingerprint: String
    /// 讀不到、沒有聲音等：不會匯入
    var problem: String?
    /// 看起來跟哪個檔案重複
    var duplicateOf: String?

    var readable: Bool { problem == nil && duration > 0 }
}

/// 匯入外部錄音檔（語音備忘錄、其他 App 錄的課），一個或多個檔案當成一堂課轉文字、整理重點和筆記。
enum AudioImporter {
    static let types: [UTType] = [.audiovisualContent, .audio, .mpeg4Audio, .mp3, .wav, .aiff, .movie, .mpeg4Movie, .quickTimeMovie]
        + [UTType(filenameExtension: "m4a"), UTType(filenameExtension: "aac"), UTType(filenameExtension: "caf")].compactMap { $0 }

    enum ImportError: LocalizedError {
        case noFiles
        case noSpace(needed: Int64)
        case convert(name: String, reason: String)

        var errorDescription: String? {
            switch self {
            case .noFiles: "沒有可以匯入的檔案。"
            case .noSpace(let needed): "手機空間不夠，大約需要 \(needed.formatted(.byteCount(style: .file)))。"
            case .convert(let name, let reason): "「\(name)」轉檔失敗：\(reason)"
            }
        }
    }

    static var stagingRoot: URL { FileManager.default.temporaryDirectory.appending(path: "ImportStaging", directoryHint: .isDirectory) }

    /// 把挑選器給的檔案搬進暫存區，讀出長度、檢查有沒有聲音。
    static func stage(_ source: URL) async -> StagedAudio {
        let name = source.lastPathComponent
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let date = fileDate(source)
        let folder = stagingRoot.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let destination = folder.appending(path: name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // 挑選器用複製模式，給的已經是我們自己的副本：直接搬，搬不動才複製（iCloud 檔案會先下載好）
            do {
                try FileManager.default.moveItem(at: source, to: destination)
            } catch {
                try FileManager.default.copyItem(at: source, to: destination)
            }
        } catch {
            return StagedAudio(url: source, name: name, size: 0, duration: 0, date: date, fingerprint: UUID().uuidString,
                               problem: "無法讀取檔案：\(error.localizedDescription)")
        }
        let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
        let asset = AVURLAsset(url: destination)
        var duration: TimeInterval = 0
        var problem: String?
        do {
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            duration = try await asset.load(.duration).seconds
            if tracks.isEmpty {
                problem = "這個檔案沒有聲音"
            } else if !duration.isFinite || duration <= 0 {
                problem = "讀不到錄音長度"
                duration = 0
            }
        } catch {
            problem = "無法讀取：\(error.localizedDescription)"
        }
        return StagedAudio(url: destination, name: name, size: size, duration: duration, date: date,
                           fingerprint: fingerprint(destination, size: size), problem: problem)
    }

    /// 大小＋開頭 1 MB 的 SHA-256
    static func fingerprint(_ url: URL, size: Int64) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return UUID().uuidString }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 1_048_576)) ?? Data()
        let hash = SHA256.hash(data: head).map { String(format: "%02x", $0) }.joined()
        return "\(size)-\(hash)"
    }

    /// 刪掉暫存的副本
    static func discard(_ files: [StagedAudio]) {
        for file in files where file.url.path.hasPrefix(stagingRoot.path) {
            try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent())
        }
    }

    /// 多個檔案依使用者排的順序首尾相接：第一個從上課時間開始，下一個接在前一個結束的地方。
    static func layout(start: Date, durations: [TimeInterval]) -> [(start: Date, end: Date)] {
        var cursor = start
        return durations.map { duration in
            let begin = cursor
            cursor = begin.addingTimeInterval(max(1, duration))
            return (begin, cursor)
        }
    }

    /// 轉檔需要的空間（原檔大小，再留一點餘裕）夠不夠
    static func freeSpace() -> Int64? {
        let values = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// 依順序轉成 m4a、建立一堂課（所有音檔都在這堂課裡）。
    /// 任何一個失敗或被取消：已經轉好的檔案刪掉，不建立課堂。
    @MainActor
    static func importLecture(files: [StagedAudio], name: String, start: Date, locale: String, subject: SchoolSubject?,
                              progress: (Int) -> Void) async throws -> UUID {
        let files = files.filter(\.readable)
        guard !files.isEmpty else { throw ImportError.noFiles }
        let needed = files.reduce(Int64(0)) { $0 + $1.size } + 50_000_000
        if let free = freeSpace(), free < needed { throw ImportError.noSpace(needed: needed) }

        let store = RecapStore.shared
        let key = DayKey.key(for: start)
        var made: [String] = []
        do {
            for (index, file) in files.enumerated() {
                try Task.checkCancellation()
                progress(index)
                let relative = "\(key)/import-\(UUID().uuidString).m4a"
                try await convert(file, to: store.audioURL(relative))
                made.append(relative)
            }
            try Task.checkCancellation()
        } catch {
            made.forEach { store.removeAudio($0) }
            throw error
        }

        let slots = layout(start: start, durations: files.map(\.duration))
        var lecture = Lecture(start: start, end: slots.last?.end ?? start, sourceLocale: locale, targetLanguage: AppSettings.shared.translationTarget)
        lecture.audioParts = zip(files, zip(made, slots)).map { file, pair in
            AudioPart(file: pair.0, start: pair.1.start, end: pair.1.end, name: file.name)
        }
        lecture.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name
        lecture.subject = subject
        lecture.recordOnly = true
        store.upsertLecture(lecture)
        discard(files)
        AppModel.shared.queue.kick(summaries: true)
        return lecture.id
    }

    /// 一律轉成 m4a（影片也只取聲音），語音辨識才讀得了
    private static func convert(_ file: StagedAudio, to destination: URL) async throws {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let asset = AVURLAsset(url: file.url)
        do {
            guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                try FileManager.default.copyItem(at: file.url, to: destination)
                return
            }
            do {
                try await export.export(to: destination, as: .m4a)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: file.url, to: destination)
            }
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: destination)
            throw CancellationError()
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw ImportError.convert(name: file.name, reason: error.localizedDescription)
        }
    }

    /// 檔案的建立時間（拿來當上課時間的預設值）。
    /// 複製模式拿到的是剛複製的檔案，建立時間會是現在，所以取建立、修改時間裡比較早的那個。
    static func fileDate(_ url: URL) -> Date? {
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return [values?.creationDate, values?.contentModificationDate].compactMap { $0 }.min()
    }
}

struct ImportAudioView: View {
    var onImported: (UUID) -> Void = { _ in }
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var files: [StagedAudio] = []
    @State private var reading = 0
    @State private var name = ""
    @State private var start = Date.now
    @State private var startEdited = false
    @State private var locale = "zh-TW"
    @State private var subject: SchoolSubject = .general
    @State private var task: Task<Void, Never>?
    /// 正在轉第幾個檔案（匯入中）
    @State private var current: Int?
    @State private var imported = false
    @State private var error: String?

    private static let languages = [("zh-TW", "中文（可中英夾雜）"), ("en-US", "英文"), ("ja-JP", "日文")]

    private var usable: [StagedAudio] { files.filter(\.readable) }
    private var totalDuration: TimeInterval { usable.reduce(0) { $0 + $1.duration } }
    private var working: Bool { current != nil }

    var body: some View {
        NavigationStack {
            Form {
                filesSection
                Section {
                    TextField("課名（選填，留空由 AI 判斷）", text: $name)
                    DatePicker("上課時間", selection: Binding(get: { start }, set: { start = $0; startEdited = true }))
                    Picker("上課語言", selection: $locale) {
                        ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    Picker("科目", selection: $subject) {
                        ForEach(SchoolSubject.allCases) { Text($0 == .general ? "由 AI 判斷" : $0.title).tag($0) }
                    }
                }
                .disabled(working)
                if let error {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("匯入錄音檔")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        task?.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("匯入") { startImport() }.disabled(usable.isEmpty || reading > 0)
                    }
                }
            }
            .interactiveDismissDisabled(working)
            .documentPicker(isPresented: $picking, types: AudioImporter.types, multiple: true) { urls in
                Task { await add(urls) }
            }
            .onDisappear {
                // 沒匯入就關掉：暫存的副本刪掉，不留任何資料
                task?.cancel()
                if !imported { AudioImporter.discard(files) }
            }
        }
    }

    private var filesSection: some View {
        Section {
            ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                FileRow(file: file, state: state(of: file, at: index))
            }
            .onMove { from, to in
                files.move(fromOffsets: from, toOffset: to)
                Haptics.selection()
            }
            .onDelete { offsets in
                AudioImporter.discard(offsets.map { files[$0] })
                files.remove(atOffsets: offsets)
                markDuplicates()
            }
            .moveDisabled(working)
            .deleteDisabled(working)
            if reading > 0 {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("讀取 \(reading) 個檔案…").foregroundStyle(.secondary)
                }
            }
            Button {
                picking = true
            } label: {
                Label(files.isEmpty ? "選擇錄音檔" : "加入更多檔案", systemImage: "waveform.badge.plus")
            }
            .disabled(working)
        } header: {
            if !usable.isEmpty {
                Text("\(usable.count) 個檔案・共 \(totalDuration.clockText)")
            }
        } footer: {
            if files.count > 1 {
                Text("按住右邊的把手拖動調整順序，會照這個順序接成一堂課；往左滑可以移除。無法讀取的檔案不會匯入。")
            } else {
                Text("可以一次選多個檔案（同一堂課分好幾段錄的），也可以選影片（只取聲音）。匯入後會在背景轉成文字，再用 \(AIConfig.engineName) 整理重點和筆記。")
            }
        }
        .environment(\.editMode, .constant(files.count > 1 && !working ? .active : .inactive))
    }

    private func state(of file: StagedAudio, at index: Int) -> FileRow.Phase {
        guard let current, file.readable else { return .idle }
        let position = usable.firstIndex(of: file) ?? index
        if position < current { return .done }
        return position == current ? .converting : .waiting
    }

    private func add(_ urls: [URL]) async {
        error = nil
        reading += urls.count
        for url in urls {
            let staged = await AudioImporter.stage(url)
            reading -= 1
            files.append(staged)
        }
        // 預設照檔案時間排；之後使用者可以自己拖
        if files.count == urls.count {
            files.sort { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        }
        markDuplicates()
        if !startEdited, let earliest = usable.compactMap(\.date).min() { start = earliest }
    }

    /// 內容一樣（大小＋開頭相同）的檔案標出來；同名但內容不同的不算
    private func markDuplicates() {
        var seen: [String: String] = [:]
        for i in files.indices {
            let key = files[i].fingerprint
            files[i].duplicateOf = seen[key]
            if seen[key] == nil { seen[key] = files[i].name }
        }
    }

    private func startImport() {
        error = nil
        current = 0
        let snapshot = files
        task = Task {
            do {
                let id = try await AudioImporter.importLecture(files: snapshot, name: name, start: start, locale: locale,
                                                               subject: subject == .general ? nil : subject) { index in
                    current = index
                }
                imported = true
                Haptics.success()
                dismiss()
                onImported(id)
            } catch is CancellationError {
                current = nil
            } catch {
                current = nil
                self.error = "匯入失敗：\(error.localizedDescription)"
                Haptics.error()
            }
        }
    }
}

private struct FileRow: View {
    enum Phase { case idle, waiting, converting, done }
    let file: StagedAudio
    let state: Phase

    var body: some View {
        HStack(spacing: 12) {
            icon.frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                if let problem = file.problem {
                    Text(problem).font(.caption).foregroundStyle(.red)
                } else {
                    Text("\(file.duration.clockText)・\(file.size.formatted(.byteCount(style: .file)))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if let other = file.duplicateOf {
                    Label("可能跟「\(other)」是同一個檔案", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var icon: some View {
        switch state {
        case .idle:
            Image(systemName: file.readable ? "waveform" : "xmark.octagon").foregroundStyle(file.readable ? Color.secondary : Color.red)
        case .waiting:
            Image(systemName: "clock").foregroundStyle(.secondary)
        case .converting:
            ProgressView()
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
    }
}
