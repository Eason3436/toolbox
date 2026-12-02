import SwiftUI
import SwiftData

/// 首頁 → 考前清單：每份清單的來源、考試日、今日／逾期／尚未安排
struct ExamListsView: View {
    @Query(sort: \Deck.sortIndex) private var decks: [Deck]
    @State private var isCreating = false
    @State private var created: Deck?

    /// 考試日近的在前，已考完的放最後
    private var exams: [Deck] {
        let today = Calendar.current.startOfDay(for: Date())
        return decks.filter(\.isExam).sorted { a, b in
            let aPast = (a.examDate ?? .distantPast) < today
            let bPast = (b.examDate ?? .distantPast) < today
            if aPast != bPast { return !aPast }
            return (a.examDate ?? .distantFuture) < (b.examDate ?? .distantFuture)
        }
    }

    var body: some View {
        let exams = exams
        List {
            if exams.isEmpty {
                EmptyLine("還沒有考前清單")
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(exams) { deck in
                        NavigationLink(value: Route.deck(deck)) {
                            ExamListRow(deck: deck)
                        }
                        .listRowBackground(Color.er.surface)
                    }
                } footer: {
                    Text("新字從今天平均排到考試前一天，考試當天不排；沒背完的留在逾期，不會併進今天。")
                        .font(.caption)
                        .foregroundStyle(Color.er.textTertiary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .erPageBackground()
        .navigationTitle("考前清單")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("新增清單", systemImage: "plus") {
                    isCreating = true
                }
            }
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

private struct ExamListRow: View {
    let deck: Deck

    var body: some View {
        let counts = ExamStudyPlanner.counts(of: deck)
        HStack(spacing: Theme.Spacing.row) {
            Image(systemName: deck.examSource?.systemImage ?? "calendar")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.er.info)
                .frame(width: 40, height: 40)
                .background(Color.er.infoContainer, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(deck.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.er.text)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Color.er.textSecondary)
                    .lineLimit(1)
                ExamCountsLine(counts: counts)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let source = deck.examSourceTitle { parts.append(source) }
        if let date = deck.examDate {
            parts.append(ExamDateText.date(date))
            parts.append(ExamDateText.countdown(to: date))
        }
        return parts.joined(separator: " · ")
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
