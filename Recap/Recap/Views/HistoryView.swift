import AppIntents
import SwiftUI

struct HistoryView: View {
    @Environment(RecapStore.self) private var store
    @State private var category = Category.days
    @State private var path = NavigationPath()
    @State private var importing = false
    @State private var query = ""

    enum Category: String, CaseIterable, Identifiable {
        case days = "每日紀錄"
        case lectures = "課堂"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                switch category {
                case .days: dayRows
                case .lectures: lectureRows
                }
            }
            .animation(.smooth, value: category)
            .safeAreaBar(edge: .top) {
                Picker("分類", selection: $category) {
                    ForEach(Category.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
            .themedList()
            .navigationTitle("紀錄")
            .searchable(text: $query, prompt: category == .days ? "搜尋日期或內容" : "搜尋課名或科目")
            .toolbar {
                if category == .lectures {
                    Button("匯入錄音檔", systemImage: "waveform.badge.plus") { importing = true }
                }
            }
            .sheet(isPresented: $importing) {
                ImportAudioView { id in path.append(LectureRoute(id: id)) }
            }
            .sensoryFeedback(.selection, trigger: category)
            .navigationDestinations()
        }
    }

    /// 沒有全天錄音、只有上課的日子，用課名當標題
    private func dayTitle(_ record: DayRecord) -> String {
        if let title = record.recap?.title { return title }
        if record.spokenSegments.isEmpty {
            let names = record.lectures.map(\.displayTitle)
            return names.isEmpty ? "沒有錄音" : names.joined(separator: "、")
        }
        return "尚未整理"
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    private var filteredDays: [String] {
        guard !trimmed.isEmpty else { return store.dayKeys }
        return store.dayKeys.filter { key in
            let record = store.day(key)
            if key.contains(trimmed) { return true }
            if record.date.formatted(.dateTime.month().day().weekday(.wide)).contains(trimmed) { return true }
            if let recap = record.recap, (recap.title + recap.overview + (record.claudeRecap ?? "")).localizedCaseInsensitiveContains(trimmed) { return true }
            return record.segments.contains { ($0.title ?? "").localizedCaseInsensitiveContains(trimmed) }
        }
    }

    private var filteredLectures: [Lecture] {
        guard !trimmed.isEmpty else { return store.allLectures }
        return store.allLectures.filter {
            $0.displayTitle.localizedCaseInsensitiveContains(trimmed)
                || ($0.subject?.title ?? "").contains(trimmed)
                || $0.start.formatted(.dateTime.month().day()).contains(trimmed)
        }
    }

    @ViewBuilder
    private var dayRows: some View {
        if store.dayKeys.isEmpty, trimmed.isEmpty {
            ContentUnavailableView("還沒有紀錄", systemImage: "calendar", description: Text("開始錄音後，每天的 Recap 會出現在這裡。"))
                .listRowBackground(Color.clear)
        }
        if trimmed.isEmpty, !store.dayKeys.isEmpty {
            ActivityCalendar { path.append(DayRoute(dayKey: $0)) }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
        }
        ForEach(filteredDays, id: \.self) { key in
            let record = store.day(key)
            NavigationLink(value: DayRoute(dayKey: key)) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(record.date.formatted(.dateTime.month().day().weekday(.wide)))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(dayTitle(record)).font(.headline)
                    HStack(spacing: 12) {
                        if !record.spokenSegments.isEmpty {
                            Label("\(record.spokenSegments.count) 段", systemImage: "waveform")
                        }
                        if !record.lectures.isEmpty {
                            Label("\(record.lectures.count) 堂課", systemImage: "graduationcap")
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    if !record.spokenSegments.isEmpty || !record.lectures.isEmpty {
                        DayRibbon(record: record, height: 6)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Theme.card)
            .swipeActions {
                Button("刪除", role: .destructive) { store.deleteDay(key) }
            }
        }
    }

    private var lectureGroups: [(day: String, items: [Lecture])] {
        let grouped = Dictionary(grouping: filteredLectures) { DayKey.key(for: $0.start) }
        return grouped.keys.sorted(by: >).map { key in
            (key, grouped[key, default: []].sorted { $0.start > $1.start })
        }
    }

    @ViewBuilder
    private var lectureRows: some View {
        if store.allLectures.isEmpty, trimmed.isEmpty {
            ContentUnavailableView("還沒有課堂紀錄", systemImage: "graduationcap",
                                   description: Text("在「課堂」分頁開始上課，或按右上角匯入錄音檔。"))
                .listRowBackground(Color.clear)
        }
        ForEach(lectureGroups, id: \.day) { group in
            Section {
                ForEach(group.items) { lecture in
                    NavigationLink(value: LectureRoute(id: lecture.id)) {
                        HistoryLectureRow(lecture: lecture)
                    }
                    .listRowBackground(Theme.card)
                    .appEntityIdentifier(EntityIdentifier(for: LectureEntity.self, identifier: lecture.id))
                    .swipeActions {
                        Button("刪除", role: .destructive) { store.deleteLecture(lecture) }
                    }
                }
            } header: {
                Text(group.items[0].start.formatted(.dateTime.month().day().weekday(.wide)))
            }
        }
    }
}

/// 紀錄頁的一堂課：科目圖示、課名、時間與長度、狀態。
private struct HistoryLectureRow: View {
    let lecture: Lecture

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: lecture.subject?.symbol ?? "graduationcap")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Theme.accent.gradient, in: .rect(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium)).lineLimit(2)
                HStack(spacing: 4) {
                    Text(lecture.start.formatted(date: .omitted, time: .shortened))
                    if let end = lecture.end {
                        Text("・\(max(1, Int(end.timeIntervalSince(lecture.start) / 60))) 分鐘")
                    }
                    if let status {
                        Text("・")
                        Text(status.0).foregroundStyle(status.1)
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    /// 沒取名的課不要再重複時間，改顯示科目或「課堂」
    private var title: String {
        if lecture.name?.isEmpty == false || lecture.summary?.title.isEmpty == false { return lecture.displayTitle }
        if let subject = lecture.subject, subject != .general { return subject.title + "課" }
        return "未命名課堂"
    }

    private var status: (String, Color)? {
        if lecture.needsTranscription { return ("轉文字中", .orange) }
        if lecture.claudeNotes != nil { return ("Muse 筆記", .secondary) }
        if lecture.richNotes != nil { return ("有筆記", .secondary) }
        return nil
    }
}

struct DayDetailView: View {
    let dayKey: String
    @Environment(RecapStore.self) private var store

    var body: some View {
        ScrollView {
            DayContentView(dayKey: dayKey, isToday: dayKey == DayKey.today)
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
        }
        .background(Theme.bg)
        .navigationTitle(store.day(dayKey).date.formatted(.dateTime.month().day().weekday()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: MarkdownExport.day(store.day(dayKey))) {
                Image(systemName: "square.and.arrow.up")
            }
        }
    }
}

struct SegmentDetailView: View {
    let route: SegmentRoute
    @State private var showRaw = false
    @State private var askConsent = false
    @Environment(RecapStore.self) private var store
    @Environment(ProcessingQueue.self) private var queue
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        content
            .correctionConsent(isPresented: $askConsent) { queue.requestCorrection(segment: route.id, dayKey: route.dayKey) }
            .userActivity(SiriScreen.segmentActivity) { activity in
                activity.title = store.day(route.dayKey).segments.first(where: { $0.id == route.id })?.title ?? "錄音片段"
                activity.appEntityIdentifier = EntityIdentifier(for: RecordingSegmentEntity.self, identifier: RecordingSegmentEntity.makeID(dayKey: route.dayKey, segmentID: route.id))
            }
    }

    @ViewBuilder
    private var content: some View {
        if let segment = store.day(route.dayKey).segments.first(where: { $0.id == route.id }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Card {
                        Text("\(segment.start.hm)–\(segment.end.hm)・\(segment.duration.clockText)")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text(segment.title ?? segment.status.label).font(.title3.bold())
                        if !segment.points.isEmpty { BulletList(items: segment.points) }
                        if !segment.todos.isEmpty {
                            TodoList(items: segment.todos, source: "Recap 錄音 \(segment.start.formatted(date: .abbreviated, time: .shortened))")
                        }
                        if let error = segment.error {
                            Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                        }
                    }
                    if let file = segment.audioFile {
                        Card { AudioPlayerView(url: store.audioURL(file)) }
                    }
                    transcriptCard(segment)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .navigationTitle(segment.start.hm)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Menu {
                    if segment.audioFile != nil {
                        Button("重新轉文字", systemImage: "text.bubble") {
                            store.updateSegment(segment.id, in: route.dayKey) { $0.status = .recorded; $0.title = nil; $0.points = []; $0.todos = [] }
                            queue.kick(summaries: true)
                        }
                    }
                    if segment.hasText, AIConfig.usesClaude {
                        Button(segment.correction == nil ? "AI 校正逐字稿" : "重新校正逐字稿", systemImage: "text.badge.checkmark") {
                            startCorrection(segment)
                        }
                        .disabled(queue.activeCorrection == segment.id || segment.correction?.state == .queued)
                    }
                    if segment.hasText {
                        Button("重新摘要", systemImage: "sparkles") {
                            store.updateSegment(segment.id, in: route.dayKey) {
                                $0.status = .transcribed
                                // Claude 逐句校正的結果留著（摘要會用它）；舊的整段改寫才重做
                                if $0.correction == nil { $0.correctedTranscript = nil }
                            }
                            queue.kick(summaries: true)
                        }
                    }
                    Button("刪除這段", systemImage: "trash", role: .destructive) {
                        store.deleteSegment(segment)
                        dismiss()
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
            }
        } else {
            ContentUnavailableView("找不到這段", systemImage: "questionmark")
        }
    }

    private func startCorrection(_ segment: Segment) {
        CorrectionRequest.start(asking: $askConsent) { queue.requestCorrection(segment: segment.id, dayKey: route.dayKey) }
    }

    private func transcriptCard(_ segment: Segment) -> some View {
        let lines = segment.correctedLines
        let review = Set(segment.correction?.reviewIDs ?? [])
        return Card {
            HStack {
                Text("逐字稿").font(.headline)
                Spacer()
                if segment.correctedTranscript != nil {
                    Toggle("原文", isOn: $showRaw).fixedSize().font(.footnote)
                }
            }
            if segment.hasText {
                CorrectionStatusRow(id: segment.id, info: segment.correction,
                                    isCurrent: segment.correction?.revision == segment.transcriptRevision,
                                    hasText: segment.hasText, hasCorrected: lines != nil) {
                    startCorrection(segment)
                }
            }
            if let lines, !showRaw {
                // Claude 逐句校正：一行對一行，不確定的句子標記待核對
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        if !line.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                if review.contains(String(index)) { ReviewMark() }
                                Text(line)
                            }
                        }
                    }
                }
                .textSelection(.enabled)
            } else if let transcript = showRaw ? segment.transcript : segment.bestTranscript, !transcript.isEmpty {
                Text(transcript).textSelection(.enabled)
                if segment.correctedTranscript != nil, segment.correction == nil, !showRaw {
                    Label("已用 AI 校正錯字", systemImage: "wand.and.sparkles").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(segment.status.label).foregroundStyle(.secondary)
            }
        }
    }
}

/// 匯出成 Markdown 文字（分享用）。
enum MarkdownExport {
    static func day(_ record: DayRecord) -> String {
        var out = "# \(record.date.formatted(.dateTime.year().month().day().weekday(.wide))) Recap\n\n"
        if let recap = record.recap {
            out += "## \(recap.title)\n\n\(recap.overview)\n\n"
            out += recap.highlights.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
            if !recap.todos.isEmpty { out += "### 待辦\n" + recap.todos.map { "- [ ] \($0)" }.joined(separator: "\n") + "\n\n" }
        }
        out += "## 時間軸\n\n"
        for segment in record.spokenSegments {
            out += "- **\(segment.start.hm)** \(segment.title ?? "")：\(segment.points.joined(separator: "；"))\n"
        }
        return out
    }

    static func lecture(_ lecture: Lecture) -> String {
        var out = "# \(lecture.displayTitle)\n\n\(lecture.start.formatted(date: .abbreviated, time: .shortened))\n\n"
        if let s = lecture.summary, !s.title.isEmpty {
            out += "## 重點\n\n\(s.overview)\n\n" + s.keyPoints.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
            if let exam = s.examPoints, !exam.isEmpty { out += "## \(lecture.subject?.isSeminar == true ? "講者強調" : "老師說會考")\n\n" + exam.map { "- \($0)" }.joined(separator: "\n") + "\n\n" }
            if !s.terms.isEmpty { out += "## 術語\n\n" + s.terms.map { "- \($0)" }.joined(separator: "\n") + "\n\n" }
            if !s.todos.isEmpty { out += "## 提醒\n\n" + s.todos.map { "- [ ] \($0)" }.joined(separator: "\n") + "\n\n" }
        }
        out += "## 逐字稿\n\n"
        for line in lecture.lines where !line.isCleared {
            out += "[\(line.offset.clockText)] \(line.text)\n"
            if let t = line.translation, !t.isEmpty { out += "> \(t)\n" }
            out += "\n"
        }
        return out
    }
}
