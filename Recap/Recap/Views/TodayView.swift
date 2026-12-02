import AppIntents
import SwiftUI

struct TodayView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    RecorderCard()
                    DayContentView(dayKey: DayKey.today, isToday: true)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Theme.bg)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .navigationTitle("今天")
            .navigationSubtitle(Date.now.formatted(.dateTime.month().day().weekday(.wide)))
            .navigationDestinations()
        }
    }
}

/// 錄音控制：深色方塊，大計時、主要動作在下面一排。
struct RecorderCard: View {
    @Environment(RecordingController.self) private var recorder
    @Environment(AppSettings.self) private var settings
    @Environment(Router.self) private var router
    @Environment(QuickRecap.self) private var quick
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if recorder.isActive {
                activeContent
            } else {
                idleContent
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(Theme.rec)
                    .transition(.opacity)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Theme.heroInk)
        .background(Theme.hero, in: .rect(cornerRadius: 24))
        .animation(.smooth, value: recorder.isActive)
        .animation(.smooth, value: recorder.isPowerSaving)
        .animation(.smooth, value: error)
    }

    private var idleContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("沒有在錄音").font(.title3.weight(.bold))
                Text(nextScheduleText ?? "按下開始，App 退到背景也會繼續收音")
                    .font(.subheadline)
                    .foregroundStyle(Theme.heroSub)
            }
            HStack(spacing: 8) {
                Button {
                    start(nil)
                } label: {
                    Label("開始錄音", systemImage: "record.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(fill: Theme.heroInk, ink: Theme.hero))

                Menu {
                    Button("錄 30 分鐘") { start(30 * 60) }
                    Button("錄 1 小時") { start(3600) }
                    Button("錄 2 小時") { start(7200) }
                    Button("錄 4 小時") { start(4 * 3600) }
                    Button("錄 8 小時") { start(8 * 3600) }
                } label: {
                    roundIcon("timer", ink: Theme.heroInk)
                }
                .accessibilityLabel("錄一段時間")
            }
        }
    }

    private var isHeld: Bool { recorder.state == .interrupted || recorder.state == .paused }

    private var activeContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(isHeld ? Color.orange : Theme.rec)
                    .symbolEffect(.pulse, isActive: recorder.state == .recording)
                Text(statusTitle + stopText)
                Spacer()
                if recorder.mode == .allDay {
                    Text("\(recorder.segmentsThisSession) 段")
                        .contentTransition(.numericText(value: Double(recorder.segmentsThisSession)))
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.heroSub)

            if let started = recorder.startedAt {
                Text(started, style: .timer)
                    .font(.system(size: 44, weight: .bold).monospacedDigit())
                    .contentTransition(.numericText())
            }
            LevelMeter(level: recorder.level).tint(Theme.heroInk)

            if recorder.isPowerSaving {
                Label("省電中：附近沒人在說話，有人靠近說話會自動恢復", systemImage: "leaf.fill")
                    .font(.footnote)
                    .foregroundStyle(Theme.heroSub)
                    .transition(.opacity)
            }

            HStack(spacing: 8) {
                Button {
                    quickRecap(15)
                } label: {
                    Label("15 分鐘重點", systemImage: "sparkles").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(fill: Theme.heroInk, ink: Theme.hero))

                Menu {
                    Button("最近 5 分鐘") { quickRecap(5) }
                    Button("最近 30 分鐘") { quickRecap(30) }
                    Button("最近 1 小時") { quickRecap(60) }
                } label: {
                    roundIcon("clock.arrow.circlepath", ink: Theme.heroInk)
                }
                .accessibilityLabel("其他時間範圍的重點")

                if isHeld {
                    Button { Task { await recorder.resume() } } label: { roundIcon("play.fill", ink: Theme.heroInk) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("繼續")
                } else {
                    Button { recorder.pause() } label: { roundIcon("pause.fill", ink: Theme.heroInk) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("暫停")
                }
                Button { Task { await recorder.stop() } } label: { roundIcon("stop.fill", ink: Theme.rec) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("停止")
            }

            if recorder.mode == .lecture {
                Button {
                    router.tab = .lecture
                } label: {
                    Label("看即時翻譯", systemImage: "captions.bubble").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(fill: Theme.heroTile, ink: Theme.heroInk))
            }
        }
    }

    private func roundIcon(_ symbol: String, ink: Color) -> some View {
        Image(systemName: symbol)
            .font(.headline)
            .foregroundStyle(ink)
            .frame(width: 44, height: 44)
            .background(Theme.heroTile, in: .circle)
            .contentShape(.circle)
    }

    private func quickRecap(_ minutes: Int) {
        Haptics.tap()
        router.showQuickRecap = true
        Task { await quick.run(minutes: minutes) }
    }

    private var statusTitle: String {
        switch recorder.state {
        case .starting: "準備中…"
        case .interrupted: "錄音被中斷"
        case .paused: "已暫停"
        default: recorder.mode == .lecture ? "課堂模式錄音中" : "錄音中"
        }
    }

    private var stopText: String {
        if let stopAt = recorder.stopAt { return "・到 \(stopAt.hm)" }
        return ""
    }

    private var nextScheduleText: String? {
        let enabled = settings.schedules.filter(\.enabled)
        guard !enabled.isEmpty else { return nil }
        if let active = settings.activeSchedule() {
            return "現在是「\(active.rule.name)」時段（到 \(active.end.hm)）"
        }
        return "排程：" + enabled.map { "\($0.name) \($0.weekdayText) \($0.timeRangeText)" }.joined(separator: "；")
    }

    private func start(_ duration: TimeInterval?) {
        error = nil
        Task {
            do {
                try await recorder.start(mode: .allDay, duration: duration, source: .manual)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// 一天的內容：色帶、Recap、待辦／下一節課、追問、時間軸卡片。今天與紀錄共用。
struct DayContentView: View {
    let dayKey: String
    var isToday = false
    @Environment(RecapStore.self) private var store
    @Environment(ProcessingQueue.self) private var queue
    @Environment(AppSettings.self) private var settings

    var body: some View {
        content
            // 螢幕感知：Siri 知道「今天／這天的 Recap」是哪一天
            .userActivity(SiriScreen.dayActivity) { activity in
                activity.title = store.day(dayKey).recap?.title ?? dayKey
                activity.appEntityIdentifier = EntityIdentifier(for: DayRecapEntity.self, identifier: dayKey)
            }
    }

    @ViewBuilder
    private var content: some View {
        let record = store.day(dayKey)
        let hasAudio = !record.segments.isEmpty || !record.lectures.isEmpty
        VStack(spacing: 12) {
            if hasAudio {
                DayRibbonCard(record: record, isToday: isToday)
            }
            recapCard(record)
            if let status = queue.statusText {
                HStack(spacing: 8) {
                    ThinkingIndicator(activity: .init(status: status))
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                    Spacer()
                }
                .padding(.horizontal, 4)
                .transition(.opacity)
            }
            if isToday {
                tiles(record)
            }
            if !record.segments.isEmpty {
                NavigationLink(value: AskRoute(scope: .day(dayKey))) {
                    HStack(spacing: 10) {
                        Image(systemName: "questionmark.bubble").foregroundStyle(Theme.accent)
                        Text(isToday ? "問今天的事…" : "問這天的事…").foregroundStyle(.secondary)
                        Spacer()
                    }
                    .font(.body)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .background(Theme.card, in: .rect(cornerRadius: 24))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            timeline(record)
        }
        .animation(.smooth, value: queue.statusText)
    }

    // MARK: Recap

    @ViewBuilder
    private func recapCard(_ record: DayRecord) -> some View {
        if let muse = record.claudeRecap, !muse.isEmpty {
            // Muse 的整理就是這天的 Recap
            MuseNotesCard(label: "Recap・Muse 整理", raw: muse,
                          sheetTitle: record.date.formatted(.dateTime.month().day().weekday()) + " Recap")
        } else {
            appRecapCard(record)
        }
    }

    private func appRecapCard(_ record: DayRecord) -> some View {
        Card {
            HStack {
                Text(record.recap.map { "Recap・\($0.generatedAt.hm)" } ?? "Recap")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.accent)
                Spacer()
                if !record.segments.isEmpty, !AIConfig.usesMuse {
                    Button {
                        Haptics.tap()
                        queue.regenerateRecap(dayKey)
                    } label: {
                        Text(record.recap == nil ? "整理" : "重新整理")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(queue.isRunning)
                }
            }
            if let recap = record.recap {
                Text(recap.title).font(.title2.bold())
                Text(recap.overview).font(.body).foregroundStyle(.secondary)
                if !recap.highlights.isEmpty {
                    BulletList(items: recap.highlights, tint: Theme.accent)
                }
                if !isToday, !recap.todos.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(recap.todos, id: \.self) { todo in
                            TodoActionCard(text: todo, source: "Recap \(record.date.formatted(.dateTime.month().day())) 錄音")
                        }
                    }
                }
                if record.recapDirty {
                    Text("有新內容，重新整理後會加進來").font(.caption).foregroundStyle(.secondary)
                }
            } else if AIConfig.usesMuse, !record.segments.isEmpty || !record.lectures.isEmpty {
                Text("逐字稿會同步給 Muse，整理好的 Recap 會自動出現在這裡。").font(.subheadline).foregroundStyle(.secondary)
            } else if record.segments.isEmpty {
                Text(isToday ? "今天還沒有錄音。開始錄音後，App 會每 5 分鐘切一段、在背景轉成文字，再用 \(AIConfig.engineName) 整理成今日 Recap。" : "這天沒有內容。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(pendingText(record)).font(.subheadline).foregroundStyle(.secondary)
            }
            if queue.readiness != .available {
                Label(queue.readiness.message, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private func pendingText(_ record: DayRecord) -> String {
        let waitingText = record.segments.filter { $0.status == .recorded }.count
        let waitingSummary = record.segments.filter { $0.status == .transcribed }.count
        var parts: [String] = []
        if waitingText > 0 { parts.append("\(waitingText) 段等待轉文字") }
        if waitingSummary > 0 { parts.append("\(waitingSummary) 段等待摘要") }
        if parts.isEmpty { return "內容整理好後會在這裡出現今日 Recap。" }
        return parts.joined(separator: "、") + "。整理完會自動產生 Recap。"
    }

    // MARK: 待辦／下一節課

    private func allTodos(_ record: DayRecord) -> [String] {
        if let todos = record.recap?.todos, !todos.isEmpty { return todos }
        var seen = Set<String>()
        return record.segments.flatMap(\.todos).filter { seen.insert($0).inserted }
    }

    @ViewBuilder
    private func tiles(_ record: DayRecord) -> some View {
        let todos = allTodos(record)
        let next = settings.timetableNext()
        if !todos.isEmpty || next != nil {
            HStack(alignment: .top, spacing: 12) {
                if !todos.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("待辦 \(todos.count)").font(.subheadline.weight(.bold)).foregroundStyle(.secondary)
                        ForEach(todos.prefix(3), id: \.self) { todo in
                            Label {
                                Text(todo).lineLimit(2)
                            } icon: {
                                Image(systemName: "circle").foregroundStyle(Theme.accent)
                            }
                            .font(.subheadline)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
                    .background(Theme.card, in: .rect(cornerRadius: 24))
                }
                if let next {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("下一節課").font(.subheadline.weight(.bold)).foregroundStyle(.secondary)
                        Spacer(minLength: 12)
                        Text(next.title).font(.title2.weight(.heavy)).lineLimit(1).minimumScaleFactor(0.7)
                        Text("\(TimetableEntry.weekdayNames[next.weekday]) \(TimetableEntry.hm(next.startMinute))")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
                    .background(Theme.card, in: .rect(cornerRadius: 24))
                }
            }
        }
    }

    // MARK: 時間軸

    @ViewBuilder
    private func timeline(_ record: DayRecord) -> some View {
        let items = timelineItems(record)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("時間軸").font(.title3.weight(.bold))
                    Spacer()
                    let silent = record.segments.filter { $0.status == .silent }.count
                    if silent > 0 { Text("\(silent) 段安靜已略過").font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 4)
                .padding(.top, 8)
                ForEach(items) { item in
                    switch item {
                    case .segment(let segment):
                        MomentCard(dayKey: dayKey, segment: segment)
                    case .lecture(let lecture):
                        LectureMomentCard(lecture: lecture)
                    }
                }
            }
        }
    }

    private func timelineItems(_ record: DayRecord) -> [TimelineItem] {
        let segments = record.spokenSegments.map(TimelineItem.segment)
        let lectures = record.lectures.map(TimelineItem.lecture)
        return (segments + lectures).sorted { $0.date > $1.date }
    }
}

enum TimelineItem: Identifiable {
    case segment(Segment)
    case lecture(Lecture)

    var id: UUID {
        switch self {
        case .segment(let s): s.id
        case .lecture(let l): l.id
        }
    }

    var date: Date {
        switch self {
        case .segment(let s): s.start
        case .lecture(let l): l.start
        }
    }
}

struct SegmentRoute: Hashable { let dayKey: String; let id: UUID }
struct LectureRoute: Hashable { let id: UUID }
struct DayRoute: Hashable { let dayKey: String }
struct AskRoute: Hashable { let scope: AskScope }

extension View {
    func navigationDestinations() -> some View {
        self
            .navigationDestination(for: SegmentRoute.self) { SegmentDetailView(route: $0) }
            .navigationDestination(for: LectureRoute.self) { LectureDetailView(id: $0.id) }
            .navigationDestination(for: DayRoute.self) { DayDetailView(dayKey: $0.dayKey) }
            .navigationDestination(for: AskRoute.self) { AskView(initialScope: $0.scope) }
    }
}

struct SegmentRow: View {
    let segment: Segment
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(segment.start.hm)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                if let title = segment.title, !title.isEmpty {
                    Text(title).font(.body.weight(.semibold))
                    if let first = segment.points.first {
                        Text(first).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                } else if let transcript = segment.transcript, !transcript.isEmpty {
                    Text(transcript.replacingOccurrences(of: "\n", with: " ")).font(.subheadline).lineLimit(2)
                    Text(segment.status.label).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(segment.status.label).font(.subheadline).foregroundStyle(segment.status == .failed ? .red : .secondary)
                }
                if !segment.todos.isEmpty {
                    Label(segment.todos.joined(separator: "、"), systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(.green).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
    }
}

struct LectureRow: View {
    let lecture: Lecture
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(lecture.start.hm)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Label(lecture.displayTitle, systemImage: "graduationcap.fill").font(.body.weight(.semibold))
                if let overview = lecture.summary?.overview, !overview.isEmpty {
                    Text(overview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                } else {
                    Text(lecture.end == nil ? "上課中" : (lecture.needsSummary ? "等待整理重點" : "\(lecture.lines.count) 句"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
    }
}
