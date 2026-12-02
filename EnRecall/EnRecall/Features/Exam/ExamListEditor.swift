import SwiftUI
import SwiftData

/// 新增／編輯考前清單：名稱、來源、考試日、加入單字。
/// 編輯時改了考試日，先給使用者看重新安排的結果，確認了才重排未完成的字（不會在背景偷偷重排）
struct ExamListEditor: View {
    enum Mode {
        case create
        case edit(Deck)
        /// 自己的牌組（例如從 Claude 匯入的雜誌單字）設成考前清單
        case convert(Deck)
    }

    let mode: Mode
    var onCreate: ((Deck) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Deck.sortIndex) private var decks: [Deck]

    @State private var name = ""
    @State private var source: ExamSource = .tutor
    @State private var sourceLabel = ""
    @State private var examDate = Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    @State private var selection: [String] = []
    @State private var isPicking = false
    @State private var isConfirmingDate = false
    @State private var didLoad = false

    private var editing: Deck? {
        if case .edit(let deck) = mode { return deck }
        return nil
    }

    private var converting: Deck? {
        if case .convert(let deck) = mode { return deck }
        return nil
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var dateChanged: Bool {
        guard let deck = editing else { return false }
        let calendar = Calendar.current
        return deck.examDate.map { calendar.startOfDay(for: $0) } != calendar.startOfDay(for: examDate)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("清單名稱，例如：雜誌 12 月小考", text: $name)
                }
                .listRowBackground(Color.er.surface)

                Section {
                    Picker("來源", selection: $source) {
                        ForEach(ExamSource.allCases) { Text($0.title).tag($0) }
                    }
                    if source == .other {
                        TextField("來源名稱（可不填）", text: $sourceLabel)
                    }
                } header: {
                    Text("來源")
                }
                .listRowBackground(Color.er.surface)

                Section {
                    DatePicker("考試日", selection: $examDate, displayedComponents: .date)
                } footer: {
                    Text(dateFooter)
                }
                .listRowBackground(Color.er.surface)

                if editing == nil && converting == nil {
                    Section {
                        Button {
                            isPicking = true
                        } label: {
                            HStack {
                                Label("選擇單字", systemImage: "text.badge.plus")
                                Spacer()
                                Text(selection.count, format: .number)
                                    .monospacedDigit()
                                    .foregroundStyle(Color.er.textSecondary)
                            }
                        }
                    } header: {
                        Text("單字")
                    } footer: {
                        Text("從現有的牌組選字；同一張卡、同一份記憶進度，不會複製一份。拍照或助理加的新字，先照原本的流程加進牌組，再放進清單。")
                    }
                    .listRowBackground(Color.er.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .erPageBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? (converting == nil ? "建立" : "設定") : "儲存") { save() }
                        .disabled(trimmedName.isEmpty)
                }
            }
            .sheet(isPresented: $isPicking) {
                CardPickerView(selection: $selection)
            }
            .confirmationDialog(rescheduleTitle, isPresented: $isConfirmingDate, titleVisibility: .visible) {
                Button("重新安排未完成的字") { commitEdit(reschedule: true) }
                Button("只改考試日") { commitEdit(reschedule: false) }
                Button("取消", role: .cancel) {}
            } message: {
                Text(rescheduleMessage)
            }
        }
        .onAppear(perform: load)
    }

    // MARK: 文字

    private var title: String {
        if editing != nil { return "編輯清單" }
        if converting != nil { return "設成考前清單" }
        return "新增考前清單"
    }

    private var newDatePreview: ExamStudyPlanner.Preview {
        if let deck = editing {
            return ExamAssignments.reschedulePreview(deck, examDate: examDate)
        }
        if let deck = converting {
            return ExamStudyPlanner.preview(count: deck.activeCards.count, now: Date(), examDate: examDate)
        }
        return ExamStudyPlanner.preview(count: selection.count, now: Date(), examDate: examDate)
    }

    private var dateFooter: String {
        let preview = newDatePreview
        if preview.days == 0 {
            return "考試日是今天或已經過了：沒有日子可以排新進度，字會放在「尚未安排」，可以直接背。"
        }
        let range = preview.minPerDay == preview.maxPerDay
            ? "\(preview.maxPerDay.formatted()) 個"
            : "\(preview.minPerDay.formatted())–\(preview.maxPerDay.formatted()) 個"
        if editing != nil {
            return "可以排 \(preview.days.formatted()) 天（考試當天不排）。"
        }
        guard preview.count > 0 else {
            return "可以排 \(preview.days.formatted()) 天：今天到考試前一天，考試當天不排新字。"
        }
        return "\(preview.count.formatted()) 個字排到 \(preview.days.formatted()) 天，每天 \(range)；考試當天不排新字。"
    }

    private var rescheduleTitle: String {
        "考試日改了，要重新安排嗎？"
    }

    private var rescheduleMessage: String {
        let preview = newDatePreview
        guard preview.count > 0 else { return "沒有未完成的字，只會改考試日。" }
        guard preview.days > 0, let first = preview.firstDay, let last = preview.lastDay else {
            return "新的考試日沒有可以排的日子：未完成的 \(preview.count.formatted()) 個字會回到「尚未安排」。已完成的不變。"
        }
        let range = preview.minPerDay == preview.maxPerDay
            ? "\(preview.maxPerDay.formatted()) 個"
            : "\(preview.minPerDay.formatted())–\(preview.maxPerDay.formatted()) 個"
        return "未完成的 \(preview.count.formatted()) 個字（含逾期）重新平均排到 \(ExamDateText.shortDay(first))–\(ExamDateText.shortDay(last))，每天 \(range)。已完成的不變。\n選「只改考試日」，已排好的日期都不動。"
    }

    // MARK: 存檔

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        if let deck = converting {
            name = deck.name
            source = deck.examSource ?? .schoolMagazine
            return
        }
        guard let deck = editing else { return }
        name = deck.name
        source = deck.examSource ?? .other
        sourceLabel = deck.examSourceLabel ?? ""
        if let date = deck.examDate { examDate = date }
    }

    private func save() {
        guard !trimmedName.isEmpty else { return }
        if editing != nil {
            if dateChanged {
                isConfirmingDate = true
            } else {
                commitEdit(reschedule: false)
            }
            return
        }
        if let deck = converting {
            applyFields(to: deck)
            deck.studyPurpose = .exam
            deck.examDate = Calendar.current.startOfDay(for: examDate)
            // 第一次設成考前清單：清單裡的字平均排進去（已經排過、完成過的不動）
            ExamAssignments.planNewList(deck, in: context)
            try? context.save()
            // 之前當自主單字書背到一半的那一輪不接著背（字序跟清單的區不同）
            ReviewSessionStore.shared.clear(deckID: deck.id)
            dismiss()
            return
        }
        create()
    }

    private func applyFields(to deck: Deck) {
        deck.name = trimmedName
        deck.examSource = source
        let label = sourceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        deck.examSourceLabel = source == .other && !label.isEmpty ? label : nil
    }

    private func create() {
        let now = Date()
        let deck = Deck(id: "custom:" + UUID().uuidString, name: trimmedName, kind: .custom,
                        sortIndex: (decks.map(\.sortIndex).max() ?? -1) + 1, createdAt: now)
        deck.studyPurpose = .exam
        deck.examDate = Calendar.current.startOfDay(for: examDate)
        // 一般複習不從考前清單出新字（照每天的考前進度）；這個設定只是跟其他自己加的牌組一致
        deck.newCardsAll = true
        applyFields(to: deck)
        context.insert(deck)

        let ids = selection
        let found = (try? context.fetch(FetchDescriptor<Card>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
        let byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // 照選的順序；已經不在的卡略過（不重建、不改 ID）
        let cards = ids.compactMap { byID[$0] }
        ExamAssignments.add(cards, to: deck, in: context, now: now)
        try? context.save()
        onCreate?(deck)
        dismiss()
    }

    private func commitEdit(reschedule: Bool) {
        guard let deck = editing else { return }
        applyFields(to: deck)
        deck.examDate = Calendar.current.startOfDay(for: examDate)
        if reschedule {
            ExamAssignments.reschedule(deck, in: context)
        }
        try? context.save()
        dismiss()
    }
}

#Preview("淺色") {
    ExamListEditor(mode: .create)
        .previewEnvironment()
}

#Preview("深色") {
    ExamListEditor(mode: .create)
        .previewEnvironment()
        .preferredColorScheme(.dark)
}
