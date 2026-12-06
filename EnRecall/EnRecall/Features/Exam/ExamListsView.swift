import SwiftUI
import SwiftData

/// 首頁 → 考前清單：每份清單一張卡（來源、考試日、倒數、一條分段進度），分「要考的」和「考完的」
struct ExamListsView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case upcoming
        case past

        var id: String { rawValue }
    }

    @Query(sort: \Deck.sortIndex) private var decks: [Deck]
    @State private var isCreating = false
    @State private var created: Deck?
    @State private var filter: Filter = .upcoming
    @State private var now = Date()
    @Environment(\.scenePhase) private var scenePhase

    /// 要考的：考試日近的在前；考完的：最近考的在前
    private func exams(_ filter: Filter) -> [Deck] {
        let today = Calendar.current.startOfDay(for: now)
        let lists = decks.filter(\.isExam)
        switch filter {
        case .upcoming:
            return lists
                .filter { ($0.examDate ?? .distantFuture) >= today }
                .sorted { ($0.examDate ?? .distantFuture) < ($1.examDate ?? .distantFuture) }
        case .past:
            return lists
                .filter { ($0.examDate ?? .distantFuture) < today }
                .sorted { ($0.examDate ?? .distantPast) > ($1.examDate ?? .distantPast) }
        }
    }

    var body: some View {
        let upcoming = exams(.upcoming)
        let past = exams(.past)
        let shown = filter == .upcoming ? upcoming : past
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Picker("清單", selection: $filter.animation(.snappy(duration: 0.25))) {
                    Text("要考的 \(upcoming.count.formatted())").tag(Filter.upcoming)
                    Text("考完的 \(past.count.formatted())").tag(Filter.past)
                }
                .pickerStyle(.segmented)
                .padding(.bottom, 4)

                if shown.isEmpty {
                    EmptyLine(filter == .upcoming ? "還沒有要考的清單" : "還沒有考完的清單")
                        .padding(.top, 40)
                } else {
                    ForEach(shown) { deck in
                        NavigationLink(value: Route.deck(deck)) {
                            ExamListCard(deck: deck, now: now)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if filter == .upcoming && !shown.isEmpty {
                    Text("新字從今天平均排到考試前一天，考試當天不排；沒背完的留在逾期，不會併進今天。")
                        .font(.caption)
                        .foregroundStyle(Color.er.textTertiary)
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, Theme.Spacing.page)
            .padding(.bottom, 24)
        }
        .erPageBackground()
        .navigationTitle("考前清單")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("新增清單", systemImage: "plus") {
                    isCreating = true
                }
            }
        }
        .onAppear { now = Date() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
        .sheet(isPresented: $isCreating) {
            ExamListEditor(mode: .create) { deck in
                created = deck
            }
        }
        .navigationDestination(item: $created) { deck in
            ExamListDetailView(deck: deck)
        }
    }
}

/// 一份清單：來源、考試日、名稱、右邊的倒數天數，下面一條「完成／今天／逾期／其他」的分段進度
struct ExamListCard: View {
    let deck: Deck
    let now: Date

    var body: some View {
        let counts = ExamStudyPlanner.counts(of: deck, now: now)
        let days = ExamDateText.daysUntil(deck.examDate, now: now)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: Theme.Spacing.row) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if let source = deck.examSourceTitle {
                            Chip(text: source, systemImage: deck.examSource?.systemImage)
                        }
                        if let date = deck.examDate {
                            Text(ExamDateText.date(date))
                                .font(.caption)
                                .foregroundStyle(Color.er.textSecondary)
                        }
                    }
                    Text(deck.name)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Color.er.text)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                CountdownBadge(days: days)
            }

            ExamProgressBar(counts: counts)

            HStack(spacing: 14) {
                Text("完成 \(Text(counts.completed, format: .number).foregroundStyle(Color.er.text).fontWeight(.semibold))／\(counts.total.formatted())")
                if counts.today > 0 {
                    Text("今天 \(Text(counts.today, format: .number).foregroundStyle(Color.er.info).fontWeight(.semibold))")
                }
                if counts.overdue > 0 {
                    Text("逾期 \(Text(counts.overdue, format: .number).foregroundStyle(Color.er.ratingHard).fontWeight(.semibold))")
                }
                if counts.unscheduled > 0 {
                    Text("未安排 \(counts.unscheduled.formatted())")
                }
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(Color.er.textSecondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.er.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.er.outline))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// 右上角的倒數：「2 天後考」；兩天內用逾期色提醒
private struct CountdownBadge: View {
    let days: Int?

    var body: some View {
        if let days {
            VStack(alignment: .trailing, spacing: 0) {
                if days > 0 {
                    Text(days, format: .number)
                        .numberFont(30, relativeTo: .title, weight: .bold)
                        .foregroundStyle(days <= 2 ? Color.er.ratingHard : Color.er.text)
                    Text("天後考")
                        .font(.caption2)
                        .foregroundStyle(Color.er.textSecondary)
                } else {
                    Text(days == 0 ? "今天考" : "已考完")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(days == 0 ? Color.er.ratingHard : Color.er.textSecondary)
                }
            }
        }
    }
}

/// 清單的分段進度：完成、今天、逾期、其他（之後、未安排）
struct ExamProgressBar: View {
    let counts: ExamStudyPlanner.Counts
    var height: CGFloat = 8

    var body: some View {
        let segments: [(Int, Color)] = [
            (counts.completed, Color.er.text),
            (counts.today, Color.er.info),
            (counts.overdue, Color.er.ratingHard),
            (counts.upcoming + counts.unscheduled, Color.er.fill),
        ].filter { $0.0 > 0 }
        let total = max(counts.total, 1)
        GeometryReader { proxy in
            let gaps = CGFloat(max(segments.count - 1, 0)) * 2
            let width = max(0, proxy.size.width - gaps)
            HStack(spacing: 2) {
                if segments.isEmpty {
                    Rectangle().fill(Color.er.fill)
                }
                ForEach(segments.indices, id: \.self) { position in
                    Rectangle()
                        .fill(segments[position].1)
                        .frame(width: width * CGFloat(segments[position].0) / CGFloat(total))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

extension ExamDateText {
    /// 今天到考試日還有幾天（今天考＝0、已考完是負的）；沒有考試日是 nil
    static func daysUntil(_ examDate: Date?, now: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard let examDate else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: examDate)).day
    }
}

#Preview("淺色") {
    NavigationStack {
        ExamListsView().appDestinations()
    }
    .previewEnvironment()
}

#Preview("深色") {
    NavigationStack {
        ExamListsView().appDestinations()
    }
    .previewEnvironment()
    .preferredColorScheme(.dark)
}
