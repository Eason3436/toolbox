import SwiftUI
import SwiftData

/// 首頁「今天」：只放今天要做的事。
/// - 最上面一張深色主卡＝「下一步」：考試最近、今天有字要背的考前清單（今天＋逾期）；沒有的話是今日複習。
///   卡上直接選背 3 個、5 個或全部
/// - 上次沒背完的那一輪（接著背）
/// - 兩條學習路徑：考前清單、自主單字書（細節進下一層）
/// - 練習：測驗、單字 PDF、單字商店
struct HomeView: View {
    @Query(sort: \Deck.sortIndex) private var decks: [Deck]
    /// 只讀今天的複習紀錄（今天的數字用）；連續天數用共用的每日張數
    @Query private var logs: [ReviewLog]
    @AppStorage(SettingsKey.dailyNewLimit) private var dailyNewLimit = AppDefaults.dailyNewLimit
    @Environment(StoreModel.self) private var store
    @Environment(StudySummaryCache.self) private var studyCache
    @Environment(\.modelContext) private var context
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.scenePhase) private var scenePhase

    @State private var session: ReviewSession?
    @State private var isQuizzing = false
    @State private var isPickingHandout = false
    @State private var isMakingHandout = false
    @State private var handoutURL: URL?
    /// 上次沒背完、最近的那一輪
    @State private var resumable: Resumable?
    /// 跨過午夜回來時重算今天／逾期
    @State private var now = Date()

    struct Resumable: Equatable {
        var snapshot: ReviewSessionSnapshot
        var deckName: String
    }

    init() {
        let start = Calendar.current.startOfDay(for: Date())
        _logs = Query(filter: #Predicate<ReviewLog> { $0.reviewedAt >= start })
    }

    private var summary: StudySummary {
        studyCache.summary(decks: decks, logs: logs, globalNewLimit: dailyNewLimit)
    }

    private var examDecks: [Deck] { decks.filter(\.isExam) }
    private var wordbookDecks: [Deck] { decks.filter { !$0.isExam } }

    var body: some View {
        let summary = summary
        let streak = studyCache.logDigest(context: context).streak()
        let exams = UpcomingExams(decks: examDecks, now: now)
        let wordbook = studyCache.summary(decks: wordbookDecks, logs: logs, globalNewLimit: dailyNewLimit).all
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(now, format: .dateTime.month().day().weekday(.wide))
                        .font(.subheadline)
                        .foregroundStyle(Color.er.textSecondary)
                    Spacer()
                    if streak > 0 {
                        Chip(text: "連續 \(streak.formatted()) 天", systemImage: "flame")
                    }
                }

                NextStepCard(step: NextStep(exams: exams, summary: summary), now: now) { session = $0 }

                if let resumable {
                    ResumeBanner(resumable: resumable) {
                        session = .resuming(resumable.snapshot)
                    } discard: {
                        withAnimation(.spring(duration: 0.3)) {
                            ReviewSessionStore.shared.clear(deckID: resumable.snapshot.deckID)
                            reloadResumable()
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                VStack(alignment: .leading, spacing: 8) {
                    HomeSectionTitle("學習路徑")
                    VStack(spacing: 0) {
                        NavigationLink(value: Route.examLists) {
                            ExamPathRow(exams: exams, hasLists: !examDecks.isEmpty)
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(Color.er.outline).padding(.leading, 66)
                        NavigationLink(value: Route.wordbook) {
                            WordbookPathRow(bookCount: wordbookDecks.count, counts: wordbook)
                        }
                        .buttonStyle(.plain)
                    }
                    .erCard(padding: 0, elevated: true)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HomeSectionTitle("練習")
                    HStack(spacing: 10) {
                        Button {
                            isQuizzing = true
                        } label: {
                            PracticeTile(title: "測驗", systemImage: "checklist")
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("中翻英、英文填空、片語填空")

                        Button(action: makeHandout) {
                            PracticeTile(title: "單字 PDF", systemImage: "doc.richtext", isBusy: isMakingHandout)
                        }
                        .buttonStyle(.plain)
                        .disabled(isMakingHandout)
                        .accessibilityHint("照上次的設定產生，長按可以改設定")
                        .contextMenu {
                            Button("PDF 設定…", systemImage: "slider.horizontal.3") { isPickingHandout = true }
                        }

                        NavigationLink(value: Route.store) {
                            PracticeTile(title: "單字商店", systemImage: "bag",
                                         badge: store.updatesAvailable(decks: decks).isEmpty ? nil : "新版")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, Theme.Spacing.page)
            .padding(.bottom, 24)
            .animation(.spring(duration: 0.35), value: resumable)
        }
        .erPageBackground()
        .navigationTitle("今天")
        .onAppear {
            now = Date()
            reloadResumable()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
        .fullScreenCover(item: $session, onDismiss: {
            now = Date()
            reloadResumable()
        }) { session in
            ReviewView(session: session)
        }
        .fullScreenCover(isPresented: $isQuizzing) {
            QuizView()
        }
        .sheet(isPresented: $isPickingHandout) {
            HandoutView()
        }
        .quickLookPreview($handoutURL)
    }

    /// 所有清單裡最近一次沒背完的那一輪
    private func reloadResumable() {
        let latest = decks.compactMap { deck -> Resumable? in
            ReviewSessionStore.shared.load(deckID: deck.id).map { Resumable(snapshot: $0, deckName: deck.name) }
        }
        .max { $0.snapshot.updatedAt < $1.snapshot.updatedAt }
        resumable = latest
    }

    /// 一鍵：照上次的設定做 PDF，做好直接預覽（可以分享、列印）
    private func makeHandout() {
        guard !isMakingHandout else { return }
        isMakingHandout = true
        Task {
            do {
                handoutURL = try await HandoutMaker.make(.saved, context: context)
            } catch {
                toasts.show(error.localizedDescription, systemImage: "doc")
            }
            isMakingHandout = false
        }
    }
}

// MARK: - 資料

/// 還沒考完的考前清單，和它們今天要背的量
struct UpcomingExams {
    struct Item {
        let deck: Deck
        let counts: ExamStudyPlanner.Counts
        var due: Int { counts.today + counts.overdue }
    }

    let items: [Item]

    @MainActor
    init(decks: [Deck], now: Date) {
        let today = Calendar.current.startOfDay(for: now)
        items = decks
            .filter { ($0.examDate ?? .distantPast) >= today }
            .sorted { ($0.examDate ?? .distantFuture) < ($1.examDate ?? .distantFuture) }
            .map { Item(deck: $0, counts: ExamStudyPlanner.counts(of: $0, now: now)) }
    }

    var due: Int { items.map(\.due).reduce(0, +) }
    /// 考試最近、今天有字要背的那一份
    var next: Item? { items.first { $0.due > 0 } }
}

/// 主卡要做的事
enum NextStep {
    case exam(UpcomingExams.Item)
    case review(StudyCounts)
    case done

    @MainActor
    init(exams: UpcomingExams, summary: StudySummary) {
        if let next = exams.next {
            self = .exam(next)
        } else if summary.all.total > 0 {
            self = .review(summary.all)
        } else {
            self = .done
        }
    }
}

// MARK: - 下一步主卡

private struct NextStepCard: View {
    let step: NextStep
    let now: Date
    let start: (ReviewSession) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(Color.er.heroTextSecondary)
                Spacer(minLength: 8)
                if let chip {
                    Chip(text: chip, style: .hero)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Color.er.heroText)
                    .lineLimit(2)
                if let total {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(total, format: .number)
                            .numberFont(52, relativeTo: .largeTitle, weight: .bold)
                            .foregroundStyle(Color.er.heroText)
                            .contentTransition(.numericText(value: Double(total)))
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(Color.er.heroTextSecondary)
                    }
                } else {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Color.er.heroTextSecondary)
                        .padding(.top, 4)
                }
            }
            .accessibilityElement(children: .combine)

            if let parts {
                SplitBar(first: parts.first, second: parts.second,
                         firstColor: Color.er.heroText, secondColor: parts.secondColor)
            }

            if let total, total > 0 {
                HStack(spacing: 8) {
                    Button {
                        start(session(.focus))
                    } label: {
                        Text("開始 \(total.formatted()) 字")
                            .font(.headline)
                            .foregroundStyle(Color.er.hero)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Color.er.heroText)
                    ForEach([3, 5], id: \.self) { n in
                        if total > n {
                            Button {
                                start(session(.quick(n)))
                            } label: {
                                Text("\(n) 字")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.er.heroText)
                                    .frame(width: 62, height: 50)
                                    .background(Color.er.heroTile, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.er.heroOutline))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("快速背 \(n) 個")
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(22)
        .background(Color.er.hero, in: shape)
        .overlay(shape.strokeBorder(Color.er.heroOutline, lineWidth: 1))
    }

    private func session(_ batch: StudyBatch) -> ReviewSession {
        switch step {
        case .exam(let item):
            .list(deckID: item.deck.id, scope: .examDue, batch: batch)
        case .review, .done:
            ReviewSession(category: nil, batch: batch)
        }
    }

    private var label: String {
        switch step {
        case .exam: "下一步・考前清單"
        case .review: "下一步・今日複習"
        case .done: "今天"
        }
    }

    private var chip: String? {
        guard case .exam(let item) = step, let date = item.deck.examDate else { return nil }
        return "\(ExamDateText.shortDay(date)) 考・\(ExamDateText.countdown(to: date, now: now))"
    }

    private var title: String {
        switch step {
        case .exam(let item): item.deck.name
        case .review: "到期的字和新字"
        case .done: "今天都背完了"
        }
    }

    private var total: Int? {
        switch step {
        case .exam(let item): item.due
        case .review(let counts): counts.total
        case .done: nil
        }
    }

    private var detail: String {
        switch step {
        case .exam(let item):
            var parts: [String] = []
            if item.counts.today > 0 { parts.append("今天 \(item.counts.today.formatted())") }
            if item.counts.overdue > 0 { parts.append("逾期 \(item.counts.overdue.formatted())") }
            return "個字・" + parts.joined(separator: "＋")
        case .review(let counts):
            var parts: [String] = []
            if counts.due > 0 { parts.append("到期 \(counts.due.formatted())") }
            if counts.new > 0 { parts.append("新字 \(counts.new.formatted())") }
            return "個字・" + parts.joined(separator: "＋")
        case .done:
            return "想多背幾個，可以到自主單字書"
        }
    }

    private var parts: (first: Int, second: Int, secondColor: Color)? {
        switch step {
        case .exam(let item): (first: item.counts.today, second: item.counts.overdue, secondColor: Color.er.ratingHard)
        case .review(let counts): (first: counts.due, second: counts.new, secondColor: Color.er.heroMuted)
        case .done: nil
        }
    }
}

/// 兩段的比例條（今天／逾期、到期／新字）
private struct SplitBar: View {
    let first: Int
    let second: Int
    let firstColor: Color
    let secondColor: Color

    var body: some View {
        let total = max(first + second, 1)
        GeometryReader { proxy in
            let width = max(0, proxy.size.width - (first > 0 && second > 0 ? 3 : 0))
            HStack(spacing: first > 0 && second > 0 ? 3 : 0) {
                if first > 0 {
                    Capsule().fill(firstColor)
                        .frame(width: width * CGFloat(first) / CGFloat(total))
                }
                if second > 0 {
                    Capsule().fill(secondColor)
                }
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

// MARK: - 接著背

private struct ResumeBanner: View {
    let resumable: HomeView.Resumable
    let resume: () -> Void
    let discard: () -> Void

    var body: some View {
        let snapshot = resumable.snapshot
        HStack(spacing: Theme.Spacing.row) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.er.text)
                .frame(width: 38, height: 38)
                .background(Color.er.fill, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("接著背")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.er.text)
                Text("\(resumable.deckName)・\(progress(snapshot))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Color.er.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("繼續", action: resume)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(Color.er.info)
        }
        .erCard(elevated: true)
        .contextMenu {
            Button("放棄這一輪", systemImage: "xmark", role: .destructive, action: discard)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "放棄這一輪", discard)
    }

    private func progress(_ snapshot: ReviewSessionSnapshot) -> String {
        let total = snapshot.cardIDs.count
        let position = min(snapshot.cursor + 1, total)
        if let limit = snapshot.limit {
            return "\(limit.formatted()) 個背到第 \(position.formatted()) 個"
        }
        return "背到第 \(position.formatted())／\(total.formatted()) 個"
    }
}

// MARK: - 學習路徑

private struct HomeSectionTitle: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.er.textSecondary)
            .padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// 考前清單：最近的考試；右邊是今天要背的字（今天＋逾期）
private struct ExamPathRow: View {
    let exams: UpcomingExams
    let hasLists: Bool

    var body: some View {
        PathRow(systemImage: "calendar", isAccent: true, title: "考前清單",
                subtitle: subtitle, count: exams.due)
    }

    private var subtitle: String {
        guard let first = exams.items.first else {
            return hasLists ? "目前沒有要考的清單" : "家教、學校雜誌、課堂的考試單字"
        }
        let date = first.deck.examDate.map { ExamDateText.shortDay($0) + " " } ?? ""
        return "\(exams.items.count.formatted()) 份・最近 \(date)\(first.deck.name)"
    }
}

/// 自主單字書：沒有期限、不算逾期；數字是這些牌組今天到期的複習和新卡
private struct WordbookPathRow: View {
    let bookCount: Int
    let counts: StudyCounts

    var body: some View {
        PathRow(systemImage: "books.vertical", isAccent: false, title: "自主單字書",
                subtitle: "\(bookCount.formatted()) 本・到期 \(counts.due.formatted())・新字 \(counts.new.formatted())",
                count: counts.total)
    }
}

private struct PathRow: View {
    let systemImage: String
    let isAccent: Bool
    let title: String
    let subtitle: String
    let count: Int

    var body: some View {
        HStack(spacing: Theme.Spacing.row) {
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .fill(isAccent ? Color.er.infoContainer : Color.er.fill)
                .frame(width: 40, height: 40)
                .overlay {
                    Image(systemName: systemImage)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(isAccent ? Color.er.info : Color.er.text)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.er.text)
                Text(subtitle)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Color.er.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if count > 0 {
                Text(count, format: .number)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.er.text)
            }
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.er.textTertiary)
        }
        .padding(Theme.Spacing.card)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 練習

private struct PracticeTile: View {
    let title: String
    let systemImage: String
    var isBusy = false
    var badge: String?

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                if isBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: systemImage)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(Color.er.text)
                }
            }
            .frame(height: 24)
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.er.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 76)
        .background(Color.er.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.er.outline))
        .overlay(alignment: .topTrailing) {
            if let badge {
                Text(badge)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.er.info)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.er.infoContainer, in: Capsule())
                    .padding(6)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

#Preview("淺色") {
    NavigationStack {
        HomeView().appDestinations()
    }
    .previewEnvironment()
}

#Preview("深色") {
    NavigationStack {
        HomeView().appDestinations()
    }
    .previewEnvironment()
    .preferredColorScheme(.dark)
}
