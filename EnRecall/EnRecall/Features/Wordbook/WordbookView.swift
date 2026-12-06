import SwiftUI
import SwiftData

/// 首頁 → 自主單字書：自己選的牌組，沒有期限、不算逾期。
/// 每本一張卡（熟悉度、今天到期），可以快速背 3／5 個或專注背，跟其他複習同一個畫面、同一份 FSRS；
/// 最下面是分類練習（記憶卡／片語／句型）
struct WordbookView: View {
    @Query(sort: \Deck.sortIndex) private var decks: [Deck]
    /// 只讀今天的複習紀錄（今天已經學了幾個新字）
    @Query private var logs: [ReviewLog]
    @AppStorage(SettingsKey.dailyNewLimit) private var dailyNewLimit = AppDefaults.dailyNewLimit
    @Environment(StudySummaryCache.self) private var studyCache

    @State private var session: ReviewSession?
    @State private var snapshots: [String: ReviewSessionSnapshot] = [:]

    init() {
        let start = Calendar.current.startOfDay(for: Date())
        _logs = Query(filter: #Predicate<ReviewLog> { $0.reviewedAt >= start })
    }

    private var books: [Deck] { decks.filter { !$0.isExam } }

    var body: some View {
        let books = books
        let overall = studyCache.summary(decks: decks, logs: logs, globalNewLimit: dailyNewLimit)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.stack) {
                Text("沒有期限，想背就背")
                    .font(.subheadline)
                    .foregroundStyle(Color.er.textSecondary)
                    .padding(.horizontal, 4)

                QuickReviewButtons(total: overall.all.total) { batch in
                    session = ReviewSession(category: nil, batch: batch)
                }

                if books.isEmpty {
                    EmptyLine("還沒有牌組，到單字商店下載或從助理加字")
                        .padding(.top, 32)
                }
                ForEach(books) { deck in
                    WordbookCard(
                        deck: deck,
                        counts: studyCache.summary(decks: [deck], logs: logs, globalNewLimit: dailyNewLimit).all,
                        mastery: studyCache.counts(of: deck),
                        snapshot: snapshots[deck.id],
                        start: { batch in session = .list(deckID: deck.id, scope: .wordbook, batch: batch) },
                        resume: { snapshot in session = .resuming(snapshot) },
                        discard: {
                            withAnimation(.spring(duration: 0.3)) {
                                ReviewSessionStore.shared.clear(deckID: deck.id)
                                snapshots[deck.id] = nil
                            }
                        }
                    )
                }

                SectionHeader(title: "分類練習")
                CategoryPracticeCard(summary: overall) { category in
                    session = ReviewSession(category: category)
                }
            }
            .padding(.horizontal, Theme.Spacing.page)
            .padding(.bottom, 24)
        }
        .erPageBackground()
        .navigationTitle("自主單字書")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.store) {
                    Image(systemName: "bag")
                }
                .accessibilityLabel("單字商店")
            }
        }
        .onAppear(perform: reloadSnapshots)
        .fullScreenCover(item: $session, onDismiss: reloadSnapshots) { session in
            ReviewView(session: session)
        }
    }

    private func reloadSnapshots() {
        var result: [String: ReviewSessionSnapshot] = [:]
        for deck in books {
            if let snapshot = ReviewSessionStore.shared.load(deckID: deck.id) {
                result[deck.id] = snapshot
            }
        }
        snapshots = result
    }
}

/// 「複習到期 N」＋「背 5 個」：所有牌組今天到期的複習和新卡
private struct QuickReviewButtons: View {
    let total: Int
    let start: (StudyBatch) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button {
                start(.focus)
            } label: {
                Text("複習到期 \(total.formatted())")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.er.onPrimary)
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(Color.er.primary)

            if total > 5 {
                Button {
                    start(.quick(5))
                } label: {
                    Label("背 5 個", systemImage: "bolt")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(Color.er.text)
            }
        }
        .disabled(total == 0)
    }
}

/// 一本單字書：名稱、熟悉度一條（熟悉／學習中／沒背過）、今天到期與新卡，下面 3 個／5 個／專注
private struct WordbookCard: View {
    let deck: Deck
    let counts: StudyCounts
    let mastery: DeckCounts
    let snapshot: ReviewSessionSnapshot?
    let start: (StudyBatch) -> Void
    let resume: (ReviewSessionSnapshot) -> Void
    let discard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: Route.deck(deck)) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: Theme.Spacing.row) {
                        IconTile(label: deck.tileLabel, style: deck.kind == .custom ? .info : .muted)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(deck.name)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Color.er.text)
                                .lineLimit(1)
                            Text(deck.isPaused ? "已暫停" : "到期 \(counts.due.formatted()) · 新卡 \(counts.new.formatted())")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(Color.er.textSecondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.forward")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.er.textTertiary)
                    }
                    MasteryBar(counts: mastery)
                    HStack(spacing: 12) {
                        legend("熟悉", mastery.mastered, color: Color.er.text)
                        legend("學習中", mastery.learning, color: Color.er.mid)
                        legend("沒背過", mastery.fresh, color: Color.er.fill)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let snapshot {
                Divider().overlay(Color.er.outline)
                ResumeSessionRow(snapshot: snapshot) {
                    resume(snapshot)
                } discard: {
                    discard()
                }
            }
            if !deck.isPaused {
                StudyStartButtons(available: counts.total, start: start)
            }
        }
        .erCard()
        .opacity(deck.isPaused ? 0.6 : 1)
    }

    private func legend(_ title: String, _ value: Int, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .overlay(Circle().strokeBorder(Color.er.outline, lineWidth: 0.5))
                .frame(width: 7, height: 7)
            Text("\(title) \(value.formatted())")
        }
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(Color.er.textSecondary)
    }
}

/// 熟悉度：熟悉／學習中／沒背過三段
private struct MasteryBar: View {
    let counts: DeckCounts

    var body: some View {
        let total = CGFloat(max(counts.total, 1))
        GeometryReader { proxy in
            let width = max(0, proxy.size.width - 4)
            HStack(spacing: 2) {
                Rectangle()
                    .fill(Color.er.text)
                    .frame(width: width * CGFloat(counts.mastered) / total)
                Rectangle()
                    .fill(Color.er.mid)
                    .frame(width: width * CGFloat(counts.learning) / total)
                Rectangle()
                    .fill(Color.er.fill)
            }
            .clipShape(Capsule())
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// 分類練習：記憶卡、片語、句型各自今天到期的
private struct CategoryPracticeCard: View {
    let summary: StudySummary
    let start: (DeckCategory) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(DeckCategory.allCases) { category in
                let counts = summary.counts(for: category)
                if category != DeckCategory.allCases.first {
                    Divider().overlay(Color.er.outline).padding(.leading, 66)
                }
                Button {
                    start(category)
                } label: {
                    HStack(spacing: Theme.Spacing.row) {
                        IconTile(label: category.tileLabel)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(category.practiceTitle)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Color.er.text)
                            Text("到期 \(counts.due.formatted()) · 新卡 \(counts.new.formatted())")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(Color.er.textSecondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.forward")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.er.textTertiary)
                    }
                    .padding(.horizontal, Theme.Spacing.card)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(counts.total == 0)
                .opacity(counts.total == 0 ? 0.5 : 1)
            }
        }
        .erCard(padding: 0)
    }
}

#Preview("淺色") {
    NavigationStack {
        WordbookView().appDestinations()
    }
    .previewEnvironment()
}

#Preview("深色") {
    NavigationStack {
        WordbookView().appDestinations()
    }
    .previewEnvironment()
    .preferredColorScheme(.dark)
}
