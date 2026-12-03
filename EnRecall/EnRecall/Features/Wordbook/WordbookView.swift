import SwiftUI
import SwiftData

/// 首頁 → 自主單字書：自己選的牌組，沒有期限、不算逾期。
/// 每本可以快速背 3／5 個或專注背，跟其他複習同一個畫面、同一份 FSRS（到期的複習＋每天新卡）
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
        List {
            if books.isEmpty {
                EmptyLine("還沒有牌組，到單字商店下載或從助理加字")
                    .listRowBackground(Color.clear)
            }
            ForEach(books) { deck in
                let counts = studyCache.summary(decks: [deck], logs: logs, globalNewLimit: dailyNewLimit).all
                Section {
                    NavigationLink(value: Route.deck(deck)) {
                        WordbookRow(deck: deck, counts: counts)
                    }
                    if let snapshot = snapshots[deck.id] {
                        ResumeSessionRow(snapshot: snapshot) {
                            session = .resuming(snapshot)
                        } discard: {
                            withAnimation(.spring(duration: 0.3)) {
                                ReviewSessionStore.shared.clear(deckID: deck.id)
                                snapshots[deck.id] = nil
                            }
                        }
                    }
                    if !deck.isPaused {
                        StudyStartButtons(available: counts.total) { batch in
                            session = .list(deckID: deck.id, scope: .wordbook, batch: batch)
                        }
                    }
                }
                .listRowBackground(Color.er.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .erPageBackground()
        .navigationTitle("自主單字書")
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

private struct WordbookRow: View {
    let deck: Deck
    let counts: StudyCounts

    var body: some View {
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
            Spacer(minLength: 0)
        }
        .opacity(deck.isPaused ? 0.55 : 1)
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
