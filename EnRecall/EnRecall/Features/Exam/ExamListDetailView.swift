import SwiftUI
import SwiftData

/// 一份考前清單：今日新進度、逾期未背、尚未安排分開放，每區都可以背 3 個、5 個或專注背完。
/// 已完成、之後的進度收起來看；它們不算進待背的數字
struct ExamListDetailView: View {
    let deck: Deck

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var links: [DeckLink]

    @State private var session: ReviewSession?
    @State private var selected: Card?
    @State private var snapshot: ReviewSessionSnapshot?
    @State private var isEditing = false
    @State private var isAdding = false
    @State private var additions: [String] = []
    @State private var isMakingPDF = false
    @State private var isConfirmingReschedule = false
    @State private var isConfirmingDelete = false
    @State private var showUpcoming = false
    @State private var showCompleted = false
    /// 刪除清單：先離開這頁，畫面不見了才刪（刪掉的資料不能再讀）
    @State private var isDeleting = false
    /// 跨過午夜回來時重算今天／逾期
    @State private var now = Date()
    @Environment(\.scenePhase) private var scenePhase

    init(deck: Deck) {
        self.deck = deck
        let prefix = deck.id + "|"
        _links = Query(filter: #Predicate<DeckLink> { $0.key.starts(with: prefix) }, sort: \DeckLink.sortIndex)
    }

    /// 清單裡的字（停用、已刪的卡不算）依區分好
    private var sections: [ExamStudyPlanner.Section: [DeckLink]] {
        let active = links
            .filter { $0.deck?.id == deck.id && ($0.card.map { !$0.isRetired } ?? false) }
            .sorted(by: ExamStudyPlanner.itemOrder)
        return Dictionary(grouping: active) {
            ExamStudyPlanner.section(scheduled: $0.scheduledDate, completedAt: $0.assignmentCompletedAt, now: now)
        }
    }

    var body: some View {
        let sections = sections
        let total = sections.values.map(\.count).reduce(0, +)
        let completed = sections[.completed]?.count ?? 0
        List {
            Section {
                ExamHeader(deck: deck, total: total, completed: completed, now: now)
            }
            .listRowBackground(Color.er.surface)

            if let snapshot {
                Section {
                    ResumeSessionRow(snapshot: snapshot) {
                        session = .resuming(snapshot)
                    } discard: {
                        withAnimation(.spring(duration: 0.3)) {
                            ReviewSessionStore.shared.clear(deckID: deck.id)
                            self.snapshot = nil
                        }
                    }
                }
                .listRowBackground(Color.er.surface)
            }

            if total == 0 {
                Section {
                    Button {
                        isAdding = true
                    } label: {
                        Label("加入單字", systemImage: "text.badge.plus")
                    }
                }
                .listRowBackground(Color.er.surface)
            }

            studySection(.today, items: sections[.today] ?? [], alwaysShow: total > 0)
            studySection(.overdue, items: sections[.overdue] ?? [])
            studySection(.unscheduled, items: sections[.unscheduled] ?? [])

            if let upcoming = sections[.upcoming], !upcoming.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showUpcoming) {
                        ForEach(upcoming) { link in
                            itemRow(link, trailing: link.scheduledDate.map(ExamDateText.shortDay))
                        }
                    } label: {
                        disclosureLabel(.upcoming, count: upcoming.count)
                    }
                }
                .listRowBackground(Color.er.surface)
            }

            if let done = sections[.completed], !done.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showCompleted) {
                        ForEach(done) { link in
                            itemRow(link, trailing: nil)
                        }
                    } label: {
                        disclosureLabel(.completed, count: done.count)
                    }
                }
                .listRowBackground(Color.er.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .erPageBackground()
        .navigationTitle(deck.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .onAppear {
            now = Date()
            // 清單自己的字（從 Claude 匯入時建在這裡的卡）補上連結；只補，不重排日期
            if !ExamAssignments.ensureLinks(for: deck, in: context).isEmpty {
                try? context.save()
            }
            reloadSnapshot()
        }
        .onDisappear {
            guard isDeleting else { return }
            ReviewSessionStore.shared.clear(deckID: deck.id)
            context.delete(deck)
            try? context.save()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
        .fullScreenCover(item: $session, onDismiss: {
            now = Date()
            reloadSnapshot()
        }) { session in
            ReviewView(session: session)
        }
        .sheet(item: $selected) { card in
            WordDetailSheet(card: card)
        }
        .sheet(isPresented: $isEditing) {
            ExamListEditor(mode: .edit(deck))
        }
        .sheet(isPresented: $isAdding, onDismiss: addSelected) {
            CardPickerView(selection: $additions, excluded: Set(links.compactMap { $0.card?.id }), excludedDeckID: deck.id)
        }
        .sheet(isPresented: $isMakingPDF) {
            HandoutView(presetDeckID: deck.id)
        }
        .confirmationDialog("重新安排未完成的字？", isPresented: $isConfirmingReschedule, titleVisibility: .visible) {
            Button("重新安排") {
                withAnimation(.spring(duration: 0.3)) {
                    ExamAssignments.reschedule(deck, in: context)
                    try? context.save()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(rescheduleMessage)
        }
        .confirmationDialog("刪除「\(deck.name)」？", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("刪除清單", role: .destructive, action: deleteList)
        } message: {
            Text(deck.cards.isEmpty
                 ? "只刪除這份清單和它的進度安排；字卡和記憶進度都留在原本的牌組。"
                 : "清單裡原本的 \(deck.cards.count.formatted()) 個字（從 Claude 匯入的）和它們的進度也會一起刪掉。")
        }
    }

    // MARK: 區塊

    @ViewBuilder
    private func studySection(_ section: ExamStudyPlanner.Section, items: [DeckLink], alwaysShow: Bool = false) -> some View {
        if !items.isEmpty || alwaysShow {
            Section {
                if let scope = StudyScope(section), !items.isEmpty {
                    StudyStartButtons(available: items.count) { batch in
                        session = .list(deckID: deck.id, scope: scope, batch: batch)
                    }
                }
                if items.isEmpty {
                    Text(emptyText(section))
                        .font(.subheadline)
                        .foregroundStyle(Color.er.textSecondary)
                }
                ForEach(items) { link in
                    itemRow(link, trailing: section == .overdue ? link.scheduledDate.map(ExamDateText.shortDay) : nil)
                }
            } header: {
                HStack {
                    Text(section.title)
                    Spacer()
                    Text(items.count, format: .number)
                        .monospacedDigit()
                }
            } footer: {
                if let note = footerText(section, count: items.count) {
                    Text(note)
                }
            }
            .listRowBackground(Color.er.surface)
        }
    }

    private func itemRow(_ link: DeckLink, trailing: String?) -> some View {
        Group {
            if let card = link.card {
                Button {
                    selected = card
                } label: {
                    HStack(spacing: 8) {
                        WordRow(card: card)
                        if let trailing {
                            Text(trailing)
                                .font(.erMonoSmall)
                                .foregroundStyle(Color.er.textTertiary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing) {
                    // 從別的牌組放進來的字才能移出；卡片和進度還在原本的牌組
                    if deck.isLinked(card) {
                        Button("移出清單", systemImage: "minus.circle", role: .destructive) {
                            remove(card)
                        }
                    }
                }
            }
        }
    }

    private func disclosureLabel(_ section: ExamStudyPlanner.Section, count: Int) -> some View {
        HStack {
            Text(section.title)
                .foregroundStyle(Color.er.text)
            Spacer()
            Text(count, format: .number)
                .monospacedDigit()
                .foregroundStyle(Color.er.textSecondary)
        }
    }

    private func emptyText(_ section: ExamStudyPlanner.Section) -> String {
        section == .today ? "今天沒有排新進度" : ""
    }

    private func footerText(_ section: ExamStudyPlanner.Section, count: Int) -> String? {
        switch section {
        case .overdue where count > 0:
            return "之前排定沒背的字留在這裡，不會加進今天的數量。"
        case .unscheduled where count > 0:
            if ExamStudyPlanner.availableDays(now: now, examDate: deck.examDate).isEmpty {
                return "考試日已到，這些字沒有日子可以排，直接在這裡背。"
            }
            return "這些字還沒排日期，可以從右上角「重新安排未完成的字」排進去。"
        default:
            return nil
        }
    }

    // MARK: 工具列

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("加入單字", systemImage: "plus") {
                isAdding = true
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("編輯清單", systemImage: "pencil") { isEditing = true }
                Button("重新安排未完成的字…", systemImage: "calendar.badge.clock") { isConfirmingReschedule = true }
                Button("做成 PDF", systemImage: "doc.richtext") { isMakingPDF = true }
                Divider()
                Button("改成自主單字書", systemImage: "book") { convertToWordbook() }
                Button("刪除清單", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("更多")
        }
    }

    private var rescheduleMessage: String {
        let preview = ExamAssignments.reschedulePreview(deck, examDate: deck.examDate, now: now)
        guard preview.count > 0 else { return "沒有未完成的字。" }
        guard preview.days > 0, let first = preview.firstDay, let last = preview.lastDay else {
            return "考試日已到，沒有日子可以排：未完成的 \(preview.count.formatted()) 個字會放在「尚未安排」。"
        }
        let range = preview.minPerDay == preview.maxPerDay
            ? "\(preview.maxPerDay.formatted()) 個"
            : "\(preview.minPerDay.formatted())–\(preview.maxPerDay.formatted()) 個"
        return "未完成的 \(preview.count.formatted()) 個字（含逾期、之後的）重新平均排到 \(ExamDateText.shortDay(first))–\(ExamDateText.shortDay(last))，每天 \(range)。已完成的不變。"
    }

    // MARK: 動作

    private func reloadSnapshot() {
        snapshot = ReviewSessionStore.shared.load(deckID: deck.id)
    }

    private func addSelected() {
        guard !additions.isEmpty else { return }
        let ids = additions
        additions = []
        let found = (try? context.fetch(FetchDescriptor<Card>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
        let byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        withAnimation(.spring(duration: 0.3)) {
            ExamAssignments.add(ids.compactMap { byID[$0] }, to: deck, in: context)
            try? context.save()
        }
    }

    private func remove(_ card: Card) {
        withAnimation(.spring(duration: 0.3)) {
            if DeckMembership.remove(card, from: deck, in: context) {
                try? context.save()
            }
        }
    }

    /// 不用考了：變回一般牌組（字和進度都不動，新字回到每天新卡）
    private func convertToWordbook() {
        ReviewSessionStore.shared.clear(deckID: deck.id)
        withAnimation(.spring(duration: 0.3)) {
            deck.studyPurpose = .wordbook
            try? context.save()
        }
    }

    private func deleteList() {
        isDeleting = true
        dismiss()
    }
}

/// 清單最上面：來源、考試日、倒數、完成進度
private struct ExamHeader: View {
    let deck: Deck
    let total: Int
    let completed: Int
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(ExamDateText.countdown(to: deck.examDate, now: now))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Color.er.text)
                Spacer(minLength: 8)
                if let source = deck.examSourceTitle {
                    Chip(text: source, systemImage: deck.examSource?.systemImage, style: .info)
                }
            }
            if let date = deck.examDate {
                Text("考試日 \(ExamDateText.date(date))")
                    .font(.subheadline)
                    .foregroundStyle(Color.er.textSecondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                LinearMeter(value: total == 0 ? 0 : Double(completed) / Double(total))
                Text("清單完成 \(completed.formatted())／\(total.formatted())")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Color.er.textSecondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

#Preview("淺色") {
    let container = PreviewData.container
    let deck = (try? container.mainContext.fetch(FetchDescriptor<Deck>()))?.first { $0.id == "custom:exam-preview" }
    NavigationStack {
        if let deck { ExamListDetailView(deck: deck) }
    }
    .previewEnvironment()
}

#Preview("深色") {
    let container = PreviewData.container
    let deck = (try? container.mainContext.fetch(FetchDescriptor<Deck>()))?.first { $0.id == "custom:exam-preview" }
    NavigationStack {
        if let deck { ExamListDetailView(deck: deck) }
    }
    .previewEnvironment()
    .preferredColorScheme(.dark)
}
