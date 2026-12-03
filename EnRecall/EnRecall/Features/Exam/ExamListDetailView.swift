import SwiftUI
import SwiftData

/// 一份考前清單：上面一個完成環＋每天的份量，下面逾期、今天、未安排的字；
/// 之後的進度、已完成的收起來。底部一條「背 N 個」先背逾期再背今天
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
    @State private var isRescheduling = false
    @State private var isConfirmingDelete = false
    /// 展開的區（逾期、今天預設只列前幾個；之後、已完成預設收起）
    @State private var expanded: Set<ExamStudyPlanner.Section> = []
    /// 刪除清單：先離開這頁，畫面不見了才刪（刪掉的資料不能再讀）
    @State private var isDeleting = false
    /// 跨過午夜回來時重算今天／逾期
    @State private var now = Date()
    @Environment(\.scenePhase) private var scenePhase

    /// 逾期、今天的區預設列幾個
    private static let collapsedLimit = 5

    init(deck: Deck) {
        self.deck = deck
        let prefix = deck.id + "|"
        _links = Query(filter: #Predicate<DeckLink> { $0.key.starts(with: prefix) }, sort: \DeckLink.sortIndex)
    }

    /// 清單裡的字（停用、已刪的卡不算）
    private var activeLinks: [DeckLink] {
        links
            .filter { $0.deck?.id == deck.id && ($0.card.map { !$0.isRetired } ?? false) }
            .sorted(by: ExamStudyPlanner.itemOrder)
    }

    var body: some View {
        let active = activeLinks
        let sections = Dictionary(grouping: active) {
            ExamStudyPlanner.section(scheduled: $0.scheduledDate, completedAt: $0.assignmentCompletedAt, now: now)
        }
        let count: (ExamStudyPlanner.Section) -> Int = { sections[$0]?.count ?? 0 }
        let due = count(.overdue) + count(.today)
        let loads = ExamStudyPlanner.dayLoads(
            scheduled: active.filter { $0.assignmentCompletedAt == nil }.map(\.scheduledDate),
            now: now, examDate: deck.examDate
        )
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.stack) {
                ExamRingHeader(deck: deck, total: active.count, completed: count(.completed),
                               today: count(.today), overdue: count(.overdue), now: now)

                if loads.count > 1 {
                    DayLoadStrip(loads: loads, now: now)
                }

                if let snapshot {
                    ResumeSessionRow(snapshot: snapshot) {
                        session = .resuming(snapshot)
                    } discard: {
                        withAnimation(.spring(duration: 0.3)) {
                            ReviewSessionStore.shared.clear(deckID: deck.id)
                            self.snapshot = nil
                        }
                    }
                    .erCard()
                }

                if active.isEmpty {
                    Button {
                        isAdding = true
                    } label: {
                        Label("加入單字", systemImage: "text.badge.plus")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.er.primary)
                    .padding(.top, 8)
                } else {
                    wordSection(.overdue, items: sections[.overdue] ?? [])
                    wordSection(.today, items: sections[.today] ?? [], alwaysShow: true)
                    unscheduledSection(sections[.unscheduled] ?? [])
                    foldedSection(.upcoming, items: sections[.upcoming] ?? [])
                    foldedSection(.completed, items: sections[.completed] ?? [])
                }
            }
            .padding(.horizontal, Theme.Spacing.page)
            .padding(.bottom, 24)
            .animation(.spring(duration: 0.3), value: expanded)
        }
        .erPageBackground()
        .navigationTitle(deck.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) {
            if due > 0 {
                DueStudyBar(overdue: count(.overdue), today: count(.today)) { batch in
                    session = .list(deckID: deck.id, scope: .examDue, batch: batch)
                }
                .padding(.horizontal, Theme.Spacing.page)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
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
        .sheet(isPresented: $isRescheduling, onDismiss: { now = Date() }) {
            ExamRescheduleSheet(deck: deck)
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

    /// 逾期、今天：列前幾個，其餘按「還有 N 個」展開
    @ViewBuilder
    private func wordSection(_ section: ExamStudyPlanner.Section, items: [DeckLink], alwaysShow: Bool = false) -> some View {
        if !items.isEmpty || alwaysShow {
            VStack(alignment: .leading, spacing: 0) {
                sectionTitle(section, count: items.count)
                if items.isEmpty {
                    Text("今天沒有排新進度")
                        .font(.subheadline)
                        .foregroundStyle(Color.er.textSecondary)
                        .padding(.horizontal, Theme.Spacing.card)
                        .padding(.bottom, 14)
                } else {
                    let isOpen = expanded.contains(section)
                    let shown = isOpen ? items : Array(items.prefix(Self.collapsedLimit))
                    wordRows(shown, showsDate: section == .overdue)
                    if items.count > Self.collapsedLimit {
                        Divider().overlay(Color.er.outline)
                        moreButton(section, hidden: items.count - shown.count)
                    }
                }
            }
            .erCard(padding: 0)
            if section == .overdue {
                Text("之前排定沒背的字留在這裡，不會加進今天的數量。")
                    .font(.caption)
                    .foregroundStyle(Color.er.textTertiary)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// 尚未安排：有自己的「3 個／5 個／專注」
    @ViewBuilder
    private func unscheduledSection(_ items: [DeckLink]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                sectionTitle(.unscheduled, count: items.count)
                StudyStartButtons(available: items.count) { batch in
                    session = .list(deckID: deck.id, scope: .examUnscheduled, batch: batch)
                }
                .padding(.horizontal, Theme.Spacing.card)
                .padding(.bottom, 6)
                let isOpen = expanded.contains(.unscheduled)
                let shown = isOpen ? items : Array(items.prefix(Self.collapsedLimit))
                Divider().overlay(Color.er.outline)
                wordRows(shown, showsDate: false)
                if items.count > Self.collapsedLimit {
                    Divider().overlay(Color.er.outline)
                    moreButton(.unscheduled, hidden: items.count - shown.count)
                }
            }
            .erCard(padding: 0)
            Text(ExamStudyPlanner.availableDays(now: now, examDate: deck.examDate).isEmpty
                 ? "考試日已到，這些字沒有日子可以排，直接在這裡背。"
                 : "這些字還沒排日期，可以從右上角「重新安排未完成的字」排進去。")
                .font(.caption)
                .foregroundStyle(Color.er.textTertiary)
                .padding(.horizontal, 4)
        }
    }

    /// 之後的進度、已完成：整區收起，點標題展開
    @ViewBuilder
    private func foldedSection(_ section: ExamStudyPlanner.Section, items: [DeckLink]) -> some View {
        if !items.isEmpty {
            let isOpen = expanded.contains(section)
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    toggle(section)
                } label: {
                    HStack(spacing: 8) {
                        Text(section.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.er.text)
                        Text(items.count, format: .number)
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Color.er.textSecondary)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.er.textTertiary)
                            .rotationEffect(.degrees(isOpen ? 0 : -90))
                            .flipsForRightToLeftLayoutDirection(true)
                    }
                    .padding(.horizontal, Theme.Spacing.card)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "已展開" : "已收起")
                if isOpen {
                    Divider().overlay(Color.er.outline)
                    wordRows(items, showsDate: section == .upcoming)
                }
            }
            .erCard(padding: 0)
        }
    }

    private func sectionTitle(_ section: ExamStudyPlanner.Section, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(section.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(section == .overdue ? Color.er.ratingHard : Color.er.text)
            Text(count, format: .number)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(Color.er.textSecondary)
            Spacer()
        }
        .padding(.horizontal, Theme.Spacing.card)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func moreButton(_ section: ExamStudyPlanner.Section, hidden: Int) -> some View {
        Button {
            toggle(section)
        } label: {
            Text(hidden > 0 ? "還有 \(hidden.formatted()) 個" : "收起")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.er.info)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func wordRows(_ items: [DeckLink], showsDate: Bool) -> some View {
        ForEach(items) { link in
            if let card = link.card {
                VStack(spacing: 0) {
                    if link.id != items.first?.id {
                        Divider().overlay(Color.er.outline).padding(.leading, Theme.Spacing.card)
                    }
                    Button {
                        selected = card
                    } label: {
                        HStack(spacing: 8) {
                            WordRow(card: card)
                            if showsDate, let day = link.scheduledDate {
                                Text(ExamDateText.shortDay(day))
                                    .font(.erMonoSmall)
                                    .foregroundStyle(Color.er.textTertiary)
                            }
                        }
                        .padding(.horizontal, Theme.Spacing.card)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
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
    }

    private func toggle(_ section: ExamStudyPlanner.Section) {
        if expanded.contains(section) {
            expanded.remove(section)
        } else {
            expanded.insert(section)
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
                Button("改考試日…", systemImage: "calendar") { isRescheduling = true }
                Button("重新安排未完成的字…", systemImage: "calendar.badge.clock") { isRescheduling = true }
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

/// 清單最上面：完成環（今天的份量用另一個顏色接在後面）、倒數、考試日、來源、三個數字
private struct ExamRingHeader: View {
    let deck: Deck
    let total: Int
    let completed: Int
    let today: Int
    let overdue: Int
    let now: Date

    var body: some View {
        let whole = Double(max(total, 1))
        let done = Double(completed) / whole
        let todayEnd = min(1, done + Double(today) / whole)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .stroke(Color.er.fill, lineWidth: 9)
                    Circle()
                        .trim(from: done, to: todayEnd)
                        .stroke(Color.er.info, style: StrokeStyle(lineWidth: 9, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                    Circle()
                        .trim(from: 0, to: done)
                        .stroke(Color.er.text, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text(completed, format: .number)
                            .numberFont(24, relativeTo: .title2, weight: .bold)
                            .foregroundStyle(Color.er.text)
                        Text("／\(total.formatted())")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(Color.er.textSecondary)
                    }
                }
                .frame(width: 88, height: 88)
                .animation(.spring(duration: 0.4), value: completed)

                VStack(alignment: .leading, spacing: 6) {
                    if let source = deck.examSourceTitle {
                        Chip(text: source, systemImage: deck.examSource?.systemImage, style: .info)
                    }
                    Text(ExamDateText.countdown(to: deck.examDate, now: now))
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Color.er.text)
                    if let date = deck.examDate {
                        Text("考試日 \(ExamDateText.date(date))")
                            .font(.subheadline)
                            .foregroundStyle(Color.er.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 0) {
                number("今天", today, color: Color.er.info)
                Divider().frame(height: 28).overlay(Color.er.outline)
                number("逾期", overdue, color: overdue > 0 ? Color.er.ratingHard : Color.er.textSecondary)
                Divider().frame(height: 28).overlay(Color.er.outline)
                number("完成", completed, color: Color.er.text)
            }
        }
        .erCard(padding: Theme.Spacing.cardLarge)
        .accessibilityElement(children: .combine)
    }

    private func number(_ title: String, _ value: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value, format: .number)
                .numberFont(20, relativeTo: .title3, weight: .semibold)
                .foregroundStyle(color)
            Text(title)
                .font(.caption)
                .foregroundStyle(Color.er.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 每天的份量：逾期一格、之後每天一格，考試日放最後
private struct DayLoadStrip: View {
    let loads: [ExamStudyPlanner.DayLoad]
    let now: Date

    private let barHeight: CGFloat = 56

    var body: some View {
        let peak = max(loads.map(\.count).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 10) {
            Text("每天的份量")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.er.text)
            ScrollView(.horizontal) {
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(loads) { load in
                        column(load, peak: peak)
                    }
                }
                .padding(.horizontal, 2)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .erCard()
    }

    private func column(_ load: ExamStudyPlanner.DayLoad, peak: Int) -> some View {
        let style = style(load.kind)
        return VStack(spacing: 4) {
            Text(load.count, format: .number)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(load.count > 0 ? style.color : Color.er.textTertiary)
                .opacity(isExam(load.kind) ? 0 : 1)
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(Color.er.fill)
                if isExam(load.kind) {
                    Image(systemName: "flag.fill")
                        .font(.caption)
                        .foregroundStyle(Color.er.ratingHard)
                        .padding(.bottom, 6)
                } else if load.count > 0 {
                    Capsule()
                        .fill(style.color)
                        .frame(height: max(6, barHeight * CGFloat(load.count) / CGFloat(peak)))
                }
            }
            .frame(width: 24, height: barHeight)
            Text(style.label)
                .font(.caption2.weight(style.isToday ? .bold : .regular))
                .monospacedDigit()
                .foregroundStyle(style.isToday ? Color.er.text : Color.er.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(minWidth: 32)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isExam(load.kind) ? "\(style.label)考試" : "\(style.label) \(load.count) 個")
    }

    private func isExam(_ kind: ExamStudyPlanner.DayLoad.Kind) -> Bool {
        if case .exam = kind { return true }
        return false
    }

    private func style(_ kind: ExamStudyPlanner.DayLoad.Kind) -> (label: String, color: Color, isToday: Bool) {
        let calendar = Calendar.current
        switch kind {
        case .overdue:
            return ("逾期", Color.er.ratingHard, false)
        case .day(let day):
            if calendar.isDate(day, inSameDayAs: now) {
                return ("今天", Color.er.info, true)
            }
            return (ExamDateText.shortDay(day), Color.er.mid, false)
        case .exam(let day):
            return (calendar.isDate(day, inSameDayAs: now) ? "今天考" : ExamDateText.shortDay(day), Color.er.ratingHard, false)
        }
    }
}

/// 底部：今天要背的（逾期先、再今天），3 字／5 字／全部
private struct DueStudyBar: View {
    let overdue: Int
    let today: Int
    let start: (StudyBatch) -> Void

    private var total: Int { overdue + today }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("今天要背")
                    .font(.caption)
                    .foregroundStyle(Color.er.textSecondary)
                Text(overdue > 0 ? "逾期 \(overdue.formatted())＋今天 \(today.formatted())" : "\(today.formatted()) 個字")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.er.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            ForEach([3, 5], id: \.self) { n in
                if total > n {
                    Button("\(n) 字") { start(.quick(n)) }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.glass)
                        .accessibilityLabel("快速背 \(n) 個")
                }
            }
            Button {
                start(.focus)
            } label: {
                Text("背 \(total.formatted()) 個")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.er.onPrimary)
            }
            .buttonStyle(.glassProminent)
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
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
