import SwiftUI
import SwiftData

/// 一輪複習：評分用 FSRS 排下次時間；學習中的卡（幾分鐘後再看）排回這一輪的最後面。
/// - 上方時間軸：前面評過的字（顏色＝當時選的記憶程度），目前這張在正中間，點回去看或改評分
/// - 右上可以復原上一張
/// - 每評一張就存檔（卡片的 FSRS、這份清單的完成狀態一起存），中途離開不會掉進度；
///   複習期間首頁、牌組那些統計先不重算（StudySummaryCache.hold），關掉才重算一次，評分不會頓
/// - 清單的一輪（考前清單的今日／逾期／未安排、自主單字書，3／5／專注）：開始時就固定字序，
///   中途加進清單的字不插進來；背到第幾個存在 ReviewSessionStore，中斷後從同一個位置接著背
struct ReviewView: View {
    /// 背完一輪可以接著「再 3 個」，所以是 State
    @State private var session: ReviewSession

    init(session: ReviewSession) {
        _session = State(initialValue: session)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var mainContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(StudySummaryCache.self) private var studyCache
    @AppStorage(SettingsKey.dailyNewLimit) private var dailyNewLimit = AppDefaults.dailyNewLimit
    @AppStorage(SettingsKey.reviewMix) private var mix: ReviewMix = .mixed
    /// 情境回想：正面先出例句挖空
    @AppStorage(SettingsKey.clozeFront) private var clozeFront = false

    @State private var context: ModelContext?
    @State private var plan = StudyPlanner.Plan()
    @State private var queue: [Card] = []
    @State private var index = 0
    @State private var isRevealed = false
    @State private var isLoaded = false
    @State private var ratedCount = 0
    @State private var history: [Step] = []
    @State private var intervals: [Rating: String] = [:]
    /// 回頭看第幾張（history 的位置）；nil＝目前這張
    @State private var viewing: Int?
    @State private var viewingIntervals: [Rating: String] = [:]
    @State private var details = DetailCache()
    @State private var lookalikeIndex: LookalikeIndex?
    /// 清單的一輪：開始時固定的字序（續接用）
    @State private var fixedIDs: [String] = []
    /// 考前清單：卡片 → 這份清單的連結（評分時記下這份清單的任務完成）
    @State private var listLinks: [String: DeckLink] = [:]
    /// 存過檔、還沒通知首頁和學習紀錄
    @State private var hasUnreportedProgress = false
    @State private var isHoldingStats = false
    /// 清單的一輪：清單名稱（上方標題）
    @State private var listName: String?
    /// 考前清單：每張卡在這份清單是哪一區（正面左上角的「逾期」「今天新進度」）
    @State private var badges: [String: FlashCardBadge] = [:]
    /// 情境回想給了幾個字母（換卡就歸零）
    @State private var hints = 0

    private let scheduler = FSRSScheduler()

    /// 評過的一張：復原、改評分用
    struct Step {
        let index: Int
        let card: Card
        let before: CardMemory
        let log: ReviewLog
        var requeued: Bool
        /// 考前清單：這張在這份清單的連結，和評分前的完成時間（復原時還原）
        var link: DeckLink?
        var completedBefore: Date?
    }

    private var isListSession: Bool { session.scope != nil && session.deckID != nil }

    private var current: Card? { queue.indices.contains(index) ? queue[index] : nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if isLoaded {
                    ReviewTimeline(
                        history: history,
                        current: current,
                        viewing: viewing,
                        onSelect: select
                    )
                    content
                } else {
                    Spacer()
                }
            }
            .padding(.horizontal, Theme.Spacing.page)
            .padding(.bottom, 8)
            .erPageBackground()
            .sensoryFeedback(.selection, trigger: ratedCount)
            .sensoryFeedback(.selection, trigger: hints)
            .onChange(of: index) { hints = 0 }
            .toolbar { toolbar }
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            guard !isLoaded else { return }
            if !isHoldingStats {
                studyCache.hold()
                isHoldingStats = true
            }
            load()
            lookalikeIndex = await LookalikeIndex.build(container: mainContext.container)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { save() }
        }
        .onDisappear {
            save()
            if isHoldingStats {
                isHoldingStats = false
                studyCache.release()
            }
        }
        .onChange(of: mix) {
            guard isLoaded, !isListSession else { return }
            rebuildUpcoming()
        }
    }

    // MARK: 畫面

    @ViewBuilder
    private var content: some View {
        if let viewing, history.indices.contains(viewing) {
            let step = history[viewing]
            FlashCardView(card: step.card, detail: details.detail(for: step.card, in: context), isFlipped: true,
                          lookalikes: lookalikes(for: step.card))
                .id("past-\(viewing)")
                .transition(.opacity)
            Spacer(minLength: 0)
            Button {
                withAnimation(.spring(duration: 0.3)) { self.viewing = nil }
            } label: {
                Label("回到目前這張", systemImage: "arrow.uturn.forward")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.glass)
            RatingBar(
                isRevealed: true,
                intervals: viewingIntervals,
                selected: Rating(rawValue: step.log.rating),
                isLocked: !canRerate(viewing),
                onReveal: {},
                onRate: { rerate(viewing, to: $0) }
            )
        } else if queue.isEmpty {
            Spacer()
            EmptyLine(emptyText)
            Spacer()
        } else if let card = current {
            FlashCardView(card: card, detail: details.detail(for: card, in: context), isFlipped: isRevealed,
                          lookalikes: lookalikes(for: card), badge: badges[card.id],
                          cloze: clozeFront ? details.cloze(for: card, in: context) : nil,
                          hints: hints,
                          onHint: { withAnimation(.snappy(duration: 0.2)) { hints += 1 } })
                .id("\(index)-\(card.id)")
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .leading).combined(with: .opacity)
                ))
                .onTapGesture { reveal() }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(isRevealed ? "" : "顯示答案")
            Spacer(minLength: 0)
            RatingBar(isRevealed: isRevealed, intervals: intervals, onReveal: reveal, onRate: rate)
        } else {
            finished
        }
    }

    private func lookalikes(for card: Card) -> [Lookalike] {
        lookalikeIndex?.lookalikes(for: card, detail: details.detail(for: card, in: context)) ?? []
    }

    private var emptyText: String {
        if isListSession { return "這一區沒有要背的字" }
        return switch mix {
        case .mixed: "沒有要複習的卡"
        case .newOnly: "今天沒有新字了"
        case .reviewOnly: "沒有要複習的卡"
        }
    }

    private var finished: some View {
        RoundSummaryView(
            results: roundResults,
            isList: isListSession,
            remaining: remainingInScope(),
            batch: session.batch,
            onMore: startNextRound,
            onClose: close
        )
    }

    /// 這一輪評過的字（同一張卡只留最後一次）
    private var roundResults: [RoundSummaryView.Result] {
        var seen: Set<String> = []
        var results: [RoundSummaryView.Result] = []
        for step in history.reversed() where seen.insert(step.card.id).inserted {
            results.append(.init(card: step.card, rating: Rating(rawValue: step.log.rating) ?? .good))
        }
        return results.reversed()
    }

    /// 同一區還有幾個字可以接著背（考前清單看這份清單、自主單字書看這本今天的量）
    private func remainingInScope() -> Int {
        guard let scope = session.scope, let deckID = session.deckID, let context else { return 0 }
        var descriptor = FetchDescriptor<Deck>(predicate: #Predicate { $0.id == deckID })
        descriptor.fetchLimit = 1
        guard let deck = try? context.fetch(descriptor).first else { return 0 }
        if scope.isExam {
            let counts = ExamStudyPlanner.counts(of: deck)
            return scope.examSections.map { counts[$0] }.reduce(0, +)
        }
        let start = Calendar.current.startOfDay(for: Date())
        let todayLogs = (try? context.fetch(FetchDescriptor<ReviewLog>(predicate: #Predicate { $0.reviewedAt >= start }))) ?? []
        let plan = StudyPlanner.plan(decks: [deck], logs: todayLogs, globalNewLimit: dailyNewLimit)
        return plan.due.count + plan.new.count
    }

    /// 背完一輪接著背：「再 3 個」或「背完剩下的」。同一個畫面重新載入，不用關掉再開
    private func startNextRound(_ batch: StudyBatch) {
        guard let scope = session.scope, let deckID = session.deckID else { return }
        save()
        history = []
        queue = []
        index = 0
        isRevealed = false
        viewing = nil
        fixedIDs = []
        listLinks = [:]
        badges = [:]
        details = DetailCache()
        withAnimation(.spring(duration: 0.35)) {
            session = .list(deckID: deckID, scope: scope, batch: batch)
            load()
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                close()
            } label: {
                Image(systemName: "xmark")
            }
            .accessibilityLabel("關閉")
        }
        ToolbarItem(placement: .principal) {
            if isLoaded {
                if let scope = session.scope {
                    // 清單的一輪：字序固定，不切換混合／新字／複習
                    VStack(spacing: 5) {
                        HStack(spacing: 8) {
                            Text(listName ?? scope.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.er.text)
                                .lineLimit(1)
                            Text(progressText)
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(Color.er.textSecondary)
                                .contentTransition(.numericText())
                        }
                        RoundProgressBar(total: fixedIDs.count, done: min(index, fixedIDs.count))
                            .frame(width: 150)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    MixSwitch(mix: $mix)
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(history.isEmpty)
            .accessibilityLabel("復原上一張")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Toggle(isOn: $clozeFront.animation(.snappy(duration: 0.25))) {
                    Label("情境回想", systemImage: "text.word.spacing")
                    Text("正面先看例句挖空，想出是哪個字")
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("更多")
        }
    }

    /// 清單的一輪：「第 2／5 個」
    private var progressText: String {
        let total = fixedIDs.count
        let position = min(index + 1, total)
        guard total > 0 else { return session.batch.title }
        return "\(position.formatted())／\(total.formatted())"
    }

    // MARK: 載入、存檔

    private func load() {
        let reviewContext = ModelContext(mainContext.container)
        reviewContext.autosaveEnabled = false
        context = reviewContext

        if let scope = session.scope, let deckID = session.deckID {
            loadList(scope: scope, deckID: deckID, in: reviewContext)
            isLoaded = true
            return
        }

        var decks = (try? reviewContext.fetch(FetchDescriptor<Deck>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        if let deckID = session.deckID {
            decks = decks.filter { $0.id == deckID }
        }
        let start = Calendar.current.startOfDay(for: Date())
        let todayLogs = (try? reviewContext.fetch(FetchDescriptor<ReviewLog>(predicate: #Predicate { $0.reviewedAt >= start }))) ?? []
        var plan = StudyPlanner.plan(decks: decks, logs: todayLogs, globalNewLimit: dailyNewLimit)
        if let category = session.category {
            plan.due = plan.due.filter { $0.deck?.category == category }
            plan.new = plan.new.filter { $0.deck?.category == category }
        }
        self.plan = plan
        queue = StudyPlanner.arrange(due: plan.due, new: plan.new, mix: mix)
        if let limit = session.batch.limit {
            queue = Array(queue.prefix(limit))
        }
        isLoaded = true
    }

    /// 清單的一輪：固定字序。續接時略過已刪、已移出清單、這份清單已完成的字
    private func loadList(scope: StudyScope, deckID: String, in context: ModelContext) {
        var descriptor = FetchDescriptor<Deck>(predicate: #Predicate { $0.id == deckID })
        descriptor.fetchLimit = 1
        guard let deck = try? context.fetch(descriptor).first else { return }
        listName = deck.name

        var links: [String: DeckLink] = [:]
        if deck.isExam {
            for link in ExamAssignments.links(of: deck, in: context) {
                if let id = link.card?.id { links[id] = link }
            }
        }
        listLinks = links
        let cardsByID = Dictionary(deck.activeCards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let isValid: (String) -> Bool = { id in
            guard cardsByID[id] != nil else { return false }
            if scope.isExam {
                // 考前清單：這份清單已經完成的字不再出（只看這份清單，不看別的牌組）
                guard let link = links[id] else { return false }
                return link.assignmentCompletedAt == nil
            }
            return true
        }

        var ids: [String]
        if let snapshot = session.resume, snapshot.deckID == deckID {
            ids = ReviewSessionStore.resumable(snapshot, isValid: isValid).cardIDs
        } else if scope.isExam {
            ids = scope.examSections.flatMap { section in
                ExamStudyPlanner.items(of: deck, in: section).compactMap { $0.card?.id }
            }
        } else {
            let start = Calendar.current.startOfDay(for: Date())
            let todayLogs = (try? context.fetch(FetchDescriptor<ReviewLog>(predicate: #Predicate { $0.reviewedAt >= start }))) ?? []
            let plan = StudyPlanner.plan(decks: [deck], logs: todayLogs, globalNewLimit: dailyNewLimit)
            ids = StudyPlanner.arrange(due: plan.due, new: plan.new, mix: .mixed).map(\.id)
        }
        var seen: Set<String> = []
        ids = ids.filter { isValid($0) && seen.insert($0).inserted }
        if session.resume == nil, let limit = session.batch.limit {
            ids = Array(ids.prefix(limit))
        }

        fixedIDs = ids
        queue = ids.compactMap { cardsByID[$0] }
        badges = scope.isExam ? Self.badges(for: queue, links: links) : [:]
        var plan = StudyPlanner.Plan()
        for card in queue { plan.deckOf[card.id] = deckID }
        self.plan = plan
        saveSnapshot()
    }

    /// 考前清單的卡：正面標出是逾期的還是今天的
    private static func badges(for cards: [Card], links: [String: DeckLink]) -> [String: FlashCardBadge] {
        let now = Date()
        var result: [String: FlashCardBadge] = [:]
        for card in cards {
            guard let link = links[card.id] else { continue }
            switch ExamStudyPlanner.section(scheduled: link.scheduledDate, completedAt: link.assignmentCompletedAt, now: now) {
            case .overdue:
                let day = link.scheduledDate.map { ExamDateText.shortDay($0) + " 該背" } ?? "逾期"
                result[card.id] = FlashCardBadge(text: "逾期・" + day, tone: .alert)
            case .today:
                result[card.id] = FlashCardBadge(text: "今天新進度", tone: .info)
            case .unscheduled:
                result[card.id] = FlashCardBadge(text: "尚未安排")
            case .upcoming:
                result[card.id] = FlashCardBadge(text: link.scheduledDate.map { "提前背・原本 " + ExamDateText.shortDay($0) } ?? "提前背")
            case .completed:
                break
            }
        }
        return result
    }

    /// 每評一張就存（卡片的 FSRS＋這份清單的完成狀態在同一個 context，一起存）
    private func persist() {
        guard let context, context.hasChanges else { return }
        if (try? context.save()) != nil {
            hasUnreportedProgress = true
        }
    }

    /// 關掉、切到背景：存檔，通知首頁、學習紀錄、提醒更新
    private func save() {
        persist()
        saveSnapshot()
        if hasUnreportedProgress {
            hasUnreportedProgress = false
            NotificationCenter.default.post(name: .studyProgressSaved, object: nil)
        }
    }

    /// 清單的一輪背到哪裡；背完就清掉
    private func saveSnapshot() {
        guard isListSession, let deckID = session.deckID, let scope = session.scope else { return }
        guard !fixedIDs.isEmpty else {
            ReviewSessionStore.shared.clear(deckID: deckID)
            return
        }
        ReviewSessionStore.shared.save(ReviewSessionSnapshot(
            deckID: deckID,
            scope: scope,
            limit: session.batch.limit,
            cardIDs: fixedIDs,
            cursor: min(index, fixedIDs.count),
            updatedAt: Date()
        ))
    }

    private func close() {
        save()
        dismiss()
    }

    /// 換「混合／新字／複習」：決定下一張起出什麼字，現在這張和已經看過的不動
    private func rebuildUpcoming() {
        // 3／5 個的一輪：數量固定，不因為換模式變多
        guard session.batch.limit == nil else { return }
        // 現在這張留著（翻開了也不動），從下一張開始照新的選擇排
        let keep = current == nil ? index : index + 1
        let shownIDs = Set(queue.prefix(keep).map(\.id))
        let requeued = queue.dropFirst(keep).filter { shownIDs.contains($0.id) }
        let fresh = StudyPlanner.arrange(due: plan.due, new: plan.new, mix: mix).filter { !shownIDs.contains($0.id) }
        withAnimation(.spring(duration: 0.35)) {
            queue = Array(queue.prefix(keep)) + fresh + requeued
        }
    }

    // MARK: 評分

    private func reveal() {
        guard !isRevealed, let card = current else { return }
        let now = Date()
        intervals = scheduler.preview(card.memory, now: now).mapValues { $0.intervalLabel(from: now) }
        withAnimation(RatingBar.morph) { isRevealed = true }
    }

    private func rate(_ rating: Rating) {
        guard let card = current, let context else { return }
        let now = Date()
        let before = card.memory
        let outcome = scheduler.next(before, rating: rating, now: now)
        card.memory = outcome.memory

        let log = ReviewLog(
            cardId: card.id,
            deckId: plan.deckOf[card.id] ?? session.deckID ?? card.deck?.id,
            rating: rating,
            stateBefore: before.state,
            reviewedAt: now,
            elapsedDays: outcome.elapsedDays,
            scheduledDays: outcome.scheduledDays
        )
        context.insert(log)

        // 考前清單：只完成這份清單的任務（別的清單、自主單字書不會跟著打勾）
        let link = listLinks[card.id]
        let completedBefore = link?.assignmentCompletedAt
        if let link, completedBefore == nil {
            link.assignmentCompletedAt = now
        }

        // 還在學習步驟（幾分鐘後再看）：排回這一輪最後面
        let requeue = outcome.memory.state.isLearning
        history.append(Step(index: index, card: card, before: before, log: log, requeued: requeue,
                            link: link, completedBefore: completedBefore))
        ratedCount += 1
        withAnimation(RatingBar.morph) {
            if requeue { queue.append(card) }
            isRevealed = false
            index += 1
        }
        persist()
        saveSnapshot()
    }

    private func undo() {
        guard let step = history.popLast() else { return }
        step.card.memory = step.before
        step.link?.assignmentCompletedAt = step.completedBefore
        context?.delete(step.log)
        defer {
            persist()
            saveSnapshot()
        }
        withAnimation(.spring(duration: 0.35)) {
            if step.requeued, let last = queue.lastIndex(where: { $0.id == step.card.id }), last > step.index {
                queue.remove(at: last)
            }
            index = step.index
            isRevealed = false
            viewing = nil
        }
    }

    // MARK: 回頭看、改評分

    private func select(_ position: Int?) {
        if let position, history.indices.contains(position) {
            let step = history[position]
            let at = step.log.reviewedAt
            viewingIntervals = scheduler.preview(step.before, now: at).mapValues { $0.intervalLabel(from: at) }
        }
        withAnimation(.spring(duration: 0.3)) { viewing = position }
    }

    /// 同一張卡後面又評過一次，就不能回頭改（後面的排程是接著這次算的）
    private func canRerate(_ position: Int) -> Bool {
        let id = history[position].card.id
        return !history.dropFirst(position + 1).contains { $0.card.id == id }
    }

    private func rerate(_ position: Int, to rating: Rating) {
        var step = history[position]
        guard rating.rawValue != step.log.rating, canRerate(position) else {
            withAnimation(.spring(duration: 0.3)) { viewing = nil }
            return
        }
        let at = step.log.reviewedAt
        let outcome = scheduler.next(step.before, rating: rating, now: at)
        step.card.memory = outcome.memory
        step.log.rating = rating.rawValue
        step.log.scheduledDays = outcome.scheduledDays
        let requeue = outcome.memory.state.isLearning
        ratedCount += 1
        withAnimation(RatingBar.morph) {
            if step.requeued, !requeue,
               let copy = queue.lastIndex(where: { $0.id == step.card.id }), copy >= index {
                queue.remove(at: copy)
                if copy == index { isRevealed = false }
            }
            if !step.requeued, requeue {
                queue.append(step.card)
            }
            step.requeued = requeue
            history[position] = step
            viewing = nil
        }
        persist()
    }
}

private extension FSRSState {
    var isLearning: Bool { self == .learning || self == .relearning }
}

/// 複習卡的完整內容：同一張只讀一次
@MainActor
final class DetailCache {
    private var store: [String: CardDetail?] = [:]

    func detail(for card: Card, in context: ModelContext?) -> CardDetail? {
        if let cached = store[card.id] { return cached }
        guard let context else { return nil }
        let detail = CardDetail.load(for: card.id, in: context)
        store[card.id] = .some(detail)
        return detail
    }

    private var clozes: [String: Cloze?] = [:]

    /// 情境回想的挖空例句：同一張只找一次
    func cloze(for card: Card, in context: ModelContext?) -> Cloze? {
        if let cached = clozes[card.id] { return cached }
        let cloze = Cloze.make(card: card, detail: detail(for: card, in: context))
        clozes[card.id] = .some(cloze)
        return cloze
    }
}

// MARK: - 上方時間軸

/// 評過的字（記憶程度的顏色）→ 目前這張。正在看的那顆固定在正中間，越往旁邊越淡、越模糊，
/// 只留左右幾顆；還沒出現的卡不畫。點前面的字回頭看
struct ReviewTimeline: View {
    let history: [ReviewView.Step]
    let current: Card?
    let viewing: Int?
    let onSelect: (Int?) -> Void

    /// 中間往旁邊留幾顆（再外面一顆是全透明的，往前移時淡入）
    private static let reach = 3
    private static let slot: CGFloat = 32

    @Environment(\.layoutDirection) private var layoutDirection

    /// 正中間是第幾顆：history 的位置，history.count 代表目前這張
    private var focus: Int { viewing ?? history.count }
    private var lastPosition: Int { current == nil ? max(history.count - 1, 0) : history.count }
    private var direction: CGFloat { layoutDirection == .rightToLeft ? -1 : 1 }

    var body: some View {
        let lower = max(0, focus - Self.reach - 1)
        let upper = min(lastPosition, focus + Self.reach + 1)
        ZStack {
            if lower <= upper {
                ForEach(Array(lower...upper), id: \.self) { position in
                    chip(at: position)
                        .modifier(TimelineFade(distance: distance(of: position), slot: Self.slot, reach: Self.reach, direction: direction))
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 36)
        .animation(.spring(duration: 0.35, bounce: 0.15), value: focus)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("這一輪的卡")
    }

    /// 離正中間幾格
    private func distance(of position: Int) -> CGFloat {
        CGFloat(position - focus)
    }

    @ViewBuilder
    private func chip(at position: Int) -> some View {
        if history.indices.contains(position) {
            pastChip(position: position, step: history[position])
        } else if let current {
            currentChip(card: current)
        }
    }

    private func pastChip(position: Int, step: ReviewView.Step) -> some View {
        let rating = Rating(rawValue: step.log.rating) ?? .good
        let isViewing = viewing == position
        return Button {
            onSelect(isViewing ? nil : position)
        } label: {
            Capsule()
                .fill(rating.color)
                .frame(width: isViewing ? 30 : 20, height: isViewing ? 14 : 10)
                .overlay(Capsule().strokeBorder(Color.er.surface, lineWidth: isViewing ? 2 : 0))
                .frame(width: Self.slot, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(step.card.word)，\(rating.title)")
        .accessibilityAddTraits(isViewing ? .isSelected : [])
    }

    private func currentChip(card: Card) -> some View {
        let label = card.isNew ? "新字" : (card.state == .review ? "複習" : "再一次")
        let isActive = viewing == nil
        return Button {
            onSelect(nil)
        } label: {
            Capsule()
                .fill(card.isNew ? Color.er.infoTrack : Color.er.outlineStrong)
                .frame(width: 26, height: 12)
                .overlay(Capsule().strokeBorder(Color.er.text, lineWidth: isActive ? 1.5 : 0).padding(-3))
                .frame(width: Self.slot, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("目前：\(label)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// 時間軸上離中間越遠：越小、越模糊、越淡（旁邊第一顆不變）
private struct TimelineFade: ViewModifier {
    let distance: CGFloat
    let slot: CGFloat
    let reach: Int
    let direction: CGFloat

    func body(content: Content) -> some View {
        let far: CGFloat = abs(distance)
        // 旁邊第一顆完全清楚，第二顆起才變小、變模糊、變淡
        let beyond: CGFloat = max(0, far - 1)
        let scale: CGFloat = max(0.6, 1 - beyond * 0.1)
        let blur: CGFloat = beyond * 1.5
        let opacity: Double = Double(max(0, 1 - beyond / CGFloat(reach)))
        let x: CGFloat = distance * slot * direction
        return content
            .scaleEffect(scale)
            .blur(radius: blur)
            .opacity(opacity)
            .offset(x: x)
            .zIndex(Double(-far))
    }
}

/// 上方的「混合／新字／複習」：點一下換下一個，字像拉霸一樣往上捲
private struct MixSwitch: View {
    @Binding var mix: ReviewMix

    private var next: ReviewMix {
        let all = ReviewMix.allCases
        let position = all.firstIndex(of: mix) ?? 0
        return all[(position + 1) % all.count]
    }

    var body: some View {
        Button {
            withAnimation(.spring(duration: 0.4, bounce: 0.35)) { mix = next }
        } label: {
            ZStack {
                Text(mix.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Color.er.text)
                    .id(mix)
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)
                    ))
            }
            .frame(minWidth: 72, minHeight: 36)
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: mix)
        .accessibilityLabel("接下來：\(mix.title)")
        .accessibilityHint("點一下換成\(next.title)")
    }
}

#Preview("淺色") {
    ReviewView(session: ReviewSession(category: nil))
        .previewEnvironment()
}

#Preview("深色") {
    ReviewView(session: ReviewSession(category: nil))
        .previewEnvironment()
        .preferredColorScheme(.dark)
}
