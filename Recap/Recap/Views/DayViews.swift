import AppIntents
import EventKit
import SwiftUI

// MARK: - 一天的色帶

/// 一天裡哪些時段在說話、上課，畫成一條色帶。
struct DayRibbon: View {
    let record: DayRecord
    var showNow = false
    var height: CGFloat = 32

    struct Span: Identifiable {
        let id: UUID
        let start: Double
        let end: Double
        let isLecture: Bool
    }

    /// 起點：平常從 6 點，有更早的錄音就往前
    var lowerHour: Double {
        let earliest = spans.map(\.start).min() ?? 6
        return min(6, floor(earliest / 3) * 3)
    }

    var spans: [Span] {
        let dayStart = Calendar.current.startOfDay(for: record.date)
        func hour(_ date: Date) -> Double { min(24, max(0, date.timeIntervalSince(dayStart) / 3600)) }
        var result = record.spokenSegments.map { Span(id: $0.id, start: hour($0.start), end: hour($0.end), isLecture: false) }
        result += record.lectures.map { Span(id: $0.id, start: hour($0.start), end: hour($0.end ?? .now), isLecture: true) }
        return result
    }

    var body: some View {
        let low = lowerHour
        let range = 24 - low
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.track)
                ForEach(spans) { span in
                    Rectangle()
                        .fill(span.isLecture ? Theme.lecture : Theme.accent)
                        .frame(width: max(2, w * (span.end - span.start) / range))
                        .offset(x: w * (span.start - low) / range)
                }
                if showNow {
                    let now = Date.now.timeIntervalSince(Calendar.current.startOfDay(for: .now)) / 3600
                    Rectangle()
                        .fill(Theme.rec)
                        .frame(width: 2)
                        .offset(x: w * (now - low) / range)
                }
            }
        }
        .frame(height: height)
        .clipShape(.rect(cornerRadius: height / 4))
        .accessibilityHidden(true)
    }
}

/// 色帶卡片：說話總長、上課堂數、時間刻度與圖例
struct DayRibbonCard: View {
    let record: DayRecord
    var isToday = false

    private var spokenMinutes: Int {
        Int(record.spokenSegments.reduce(0) { $0 + $1.duration } / 60)
    }

    var body: some View {
        let ribbon = DayRibbon(record: record, showNow: isToday)
        let low = Int(ribbon.lowerHour)
        let step = (24 - low) / 6
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("說話 \(Duration.seconds(spokenMinutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))")
                    .font(.subheadline.weight(.bold))
                Spacer()
                if !record.lectures.isEmpty {
                    Text("\(record.lectures.count) 堂課").font(.footnote).foregroundStyle(.secondary)
                }
            }
            ribbon
            HStack {
                ForEach(0...6, id: \.self) { i in
                    Text(String(format: "%02d", low + i * step))
                    if i < 6 { Spacer(minLength: 0) }
                }
            }
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(.secondary)
            HStack(spacing: 14) {
                legend(Theme.accent, "對話")
                legend(Theme.lecture, "上課")
                if isToday {
                    HStack(spacing: 6) { Rectangle().fill(Theme.rec).frame(width: 2, height: 12); Text("現在") }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Theme.card, in: .rect(cornerRadius: 24))
        .accessibilityElement(children: .combine)
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            Text(text)
        }
    }
}

// MARK: - 待辦動作卡

private struct CalendarDraft: Identifiable {
    let id = UUID()
    let event: EKEvent
}

/// 一則待辦：下面一顆「加到提醒事項」，文字裡有日期時再多一顆「加到行事曆」。
struct TodoActionCard: View {
    let text: String
    var source: String? = nil
    @State private var added = false
    @State private var draft: CalendarDraft?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: added ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(added ? Theme.accent : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 18) {
                Button(added ? "已加到提醒事項" : "加到提醒事項") { addReminder() }
                    .disabled(added)
                if CalendarActions.detectDate(in: text) != nil {
                    Button("加到行事曆") {
                        draft = CalendarDraft(event: CalendarActions.draftEvent(text, notes: source))
                    }
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .buttonStyle(.plain)
            .padding(.leading, 28)
            if let message {
                Text(message).font(.footnote).foregroundStyle(.orange).padding(.leading, 28)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bg, in: .rect(cornerRadius: 20))
        .sensoryFeedback(.success, trigger: added)
        .animation(.smooth, value: added)
        .sheet(item: $draft) { EventEditor(event: $0.event) }
    }

    private func addReminder() {
        message = nil
        Task {
            do {
                try await CalendarActions.addReminder(text, notes: source)
                added = true
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

// MARK: - 時間軸卡片

/// 一段對話：時間・長度、標題、摘要（可展開），下面是待辦動作卡。
struct MomentCard: View {
    let dayKey: String
    let segment: Segment
    @State private var expanded = false

    private var summary: String? {
        if !segment.points.isEmpty { return segment.points.joined(separator: "；") }
        if let t = segment.bestTranscript, !t.isEmpty { return t.replacingOccurrences(of: "\n", with: " ") }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: SegmentRoute(dayKey: dayKey, id: segment.id)) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform")
                        Text("\(segment.start.hm)・\(max(1, Int(segment.duration / 60))) 分鐘")
                        if segment.title == nil {
                            Text("・\(segment.status.label)")
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    Text(segment.title?.isEmpty == false ? segment.title! : "對話")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                    if let summary {
                        Text(summary)
                            .font(.body)
                            .foregroundStyle(.primary)
                            .lineLimit(expanded ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if let summary, summary.count > 60 {
                Button(expanded ? "收起" : "更多") { expanded.toggle() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
            }

            ForEach(segment.todos, id: \.self) { todo in
                TodoActionCard(text: todo, source: "Recap \(segment.start.formatted(.dateTime.month().day())) \(segment.start.hm) 錄音")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 28))
        .animation(.smooth, value: expanded)
        .appEntityIdentifier(EntityIdentifier(for: RecordingSegmentEntity.self, identifier: RecordingSegmentEntity.makeID(dayKey: dayKey, segmentID: segment.id)))
    }
}

/// 一堂課：左邊一條上課色，時間・長度・科目、課名、摘要、老師交代的事。
struct LectureMomentCard: View {
    let lecture: Lecture

    private var minutes: Int { max(1, Int((lecture.end ?? .now).timeIntervalSince(lecture.start) / 60)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: LectureRoute(id: lecture.id)) {
                HStack(alignment: .top, spacing: 12) {
                    Capsule().fill(Theme.lecture).frame(width: 4)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: lecture.subject?.symbol ?? "graduationcap")
                            Text("\(lecture.start.hm)・\(minutes) 分鐘・課堂")
                            Spacer(minLength: 0)
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        Text(lecture.displayTitle).font(.title3.weight(.bold)).foregroundStyle(.primary)
                        if let overview = lecture.summary?.overview, !overview.isEmpty {
                            Text(overview).lineLimit(3).foregroundStyle(.primary)
                        } else {
                            Text(lecture.end == nil ? "上課中" : (lecture.needsSummary ? "等待整理重點" : "\(lecture.lines.count) 句"))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            ForEach(lecture.summary?.todos ?? [], id: \.self) { todo in
                TodoActionCard(text: todo, source: "Recap 課堂：\(lecture.displayTitle)")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 28))
        .appEntityIdentifier(EntityIdentifier(for: LectureEntity.self, identifier: lecture.id))
    }
}

// MARK: - 紀錄頁的熱度月曆

/// 最近三週，每天說話越多格子越深；點有紀錄的日子進去看。
struct ActivityCalendar: View {
    /// 點有紀錄的日子（交給紀錄頁推進去；放在 List 裡用 NavigationLink 會多一個箭頭、格子被擠扁）
    var onSelect: (String) -> Void = { _ in }
    @Environment(RecapStore.self) private var store

    private var days: [Date] {
        var cal = Calendar.current
        cal.firstWeekday = 2
        let today = cal.startOfDay(for: .now)
        let weekStart = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let first = cal.date(byAdding: .day, value: -14, to: weekStart) ?? weekStart
        return (0..<21).compactMap { cal.date(byAdding: .day, value: $0, to: first) }
    }

    private var weekdaySymbols: [String] {
        let s = Calendar.current.veryShortStandaloneWeekdaySymbols
        return Array(s[1...]) + [s[0]]
    }

    var body: some View {
        let keys = Set(store.dayKeys)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("最近三週").font(.subheadline.weight(.bold))
                Spacer()
                Text("顏色越深，錄得越多").font(.caption).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                ForEach(days, id: \.self) { day in
                    cell(day, hasRecord: keys.contains(DayKey.key(for: day)))
                }
            }
        }
        .padding(16)
        .background(Theme.card, in: .rect(cornerRadius: 24))
    }

    /// 對話加上課的分鐘數
    private func spokenMinutes(_ key: String, hasRecord: Bool) -> Double {
        guard hasRecord else { return 0 }
        let record = store.day(key)
        let talk = record.spokenSegments.reduce(0) { $0 + $1.duration }
        let lectures = record.lectures.reduce(0) { $0 + ($1.end ?? .now).timeIntervalSince($1.start) }
        return (talk + lectures) / 60
    }

    private func heatLevel(_ minutes: Double) -> Int {
        if minutes <= 0 { return 0 }
        if minutes < 30 { return 1 }
        return minutes < 90 ? 2 : 3
    }

    private func fill(_ level: Int) -> Color {
        let strength: [Double] = [0, 0.3, 0.65, 1]
        return level == 0 ? Theme.track : Theme.accent.opacity(strength[level])
    }

    private func ink(_ level: Int, future: Bool) -> Color {
        if level >= 2 { return Theme.onAccent }
        return future ? Color.secondary.opacity(0.5) : Color.secondary
    }

    @ViewBuilder
    private func cell(_ day: Date, hasRecord: Bool) -> some View {
        let key = DayKey.key(for: day)
        let minutes: Double = spokenMinutes(key, hasRecord: hasRecord)
        let level: Int = heatLevel(minutes)
        let isToday = Calendar.current.isDateInToday(day)
        let label = Text(day.formatted(.dateTime.day()))
            .font(.caption.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(ink(level, future: day > .now))
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(fill(level), in: .rect(cornerRadius: 8))
            .overlay {
                if isToday { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.rec, lineWidth: 2) }
            }
        if hasRecord {
            Button { onSelect(key) } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel("\(day.formatted(.dateTime.month().day()))，錄了 \(Int(minutes)) 分鐘")
        } else {
            label.accessibilityHidden(true)
        }
    }
}
