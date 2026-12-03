import SwiftUI
import SwiftData

/// 從現有的牌組選字放進考前清單：搜尋單字一個一個選，或整個牌組一起加。
/// 只回傳卡片 ID，加進清單時建連結，不複製卡片、不產生新 ID
struct CardPickerView: View {
    @Binding var selection: [String]
    /// 已經在清單裡的字（顯示「已在清單」，不能再選）
    var excluded: Set<String> = []
    /// 不列出的牌組（清單自己）
    var excludedDeckID: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Deck.sortIndex) private var decks: [Deck]

    enum Mode: String, CaseIterable, Identifiable {
        case decks
        case words

        var id: String { rawValue }
        var title: String {
            switch self {
            case .decks: "整個牌組"
            case .words: "搜尋單字"
            }
        }
    }

    @State private var mode: Mode = .decks
    @State private var query = ""
    @State private var results: [Card] = []
    @State private var draft: [String] = []
    @State private var draftSet: Set<String> = []
    @State private var didLoad = false
    /// 每個牌組可以選的字：打開時讀一次（點選時不用把上千張卡重排一遍）
    @State private var deckCards: [String: [String]] = [:]

    private var sourceDecks: [Deck] {
        decks.filter { $0.id != excludedDeckID }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("加入方式", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                switch mode {
                case .decks:
                    decksSection
                case .words:
                    wordsSection
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .erPageBackground()
            .navigationTitle("選擇單字")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜尋單字或中文")
            .onChange(of: query) { _, text in
                if !text.isEmpty { mode = .words }
            }
            .task(id: query) { search() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(draft.isEmpty ? "完成" : "完成（\(draft.count.formatted())）") {
                        selection = draft
                        dismiss()
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: draft.count)
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            draft = selection
            draftSet = Set(selection)
            for deck in sourceDecks {
                deckCards[deck.id] = deck.orderedActiveCards.map(\.id).filter { !excluded.contains($0) }
            }
        }
    }

    // MARK: 整個牌組

    @ViewBuilder
    private var decksSection: some View {
        if sourceDecks.isEmpty {
            EmptyLine("還沒有牌組")
                .listRowBackground(Color.clear)
        } else {
            Section {
                ForEach(sourceDecks) { deck in
                    let ids = candidateIDs(of: deck)
                    let picked = ids.filter { draftSet.contains($0) }.count
                    Button {
                        toggleDeck(ids, allPicked: picked == ids.count && !ids.isEmpty)
                    } label: {
                        HStack(spacing: Theme.Spacing.row) {
                            IconTile(label: deck.tileLabel, size: 36, style: deck.kind == .custom ? .info : .muted)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(deck.name)
                                    .font(.body)
                                    .foregroundStyle(Color.er.text)
                                    .lineLimit(1)
                                Text(picked > 0 ? "已選 \(picked.formatted())／\(ids.count.formatted())" : deck.category.countText(ids.count))
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(Color.er.textSecondary)
                            }
                            Spacer(minLength: 8)
                            checkmark(picked == ids.count && !ids.isEmpty, partial: picked > 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(ids.isEmpty)
                    .listRowBackground(Color.er.surface)
                }
            } footer: {
                Text("點一下整組加入，再點一下取消；已經在清單裡的字不會重複。")
            }
        }
    }

    /// 牌組裡可以選的字（照牌組順序，已在清單的不算）
    private func candidateIDs(of deck: Deck) -> [String] {
        deckCards[deck.id] ?? []
    }

    private func toggleDeck(_ ids: [String], allPicked: Bool) {
        withAnimation(.spring(duration: 0.25)) {
            if allPicked {
                let remove = Set(ids)
                draft.removeAll { remove.contains($0) }
                draftSet.subtract(remove)
            } else {
                for id in ids where draftSet.insert(id).inserted {
                    draft.append(id)
                }
            }
        }
    }

    // MARK: 搜尋單字

    @ViewBuilder
    private var wordsSection: some View {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            EmptyLine("輸入英文或中文搜尋")
                .listRowBackground(Color.clear)
        } else if results.isEmpty {
            EmptyLine("沒有符合的單字")
                .listRowBackground(Color.clear)
        } else {
            Section {
                ForEach(results) { card in
                    let isIn = excluded.contains(card.id)
                    Button {
                        toggle(card.id)
                    } label: {
                        HStack(spacing: 10) {
                            WordRow(card: card, highlight: query, showDeck: true)
                            if isIn {
                                Text("已在清單")
                                    .font(.caption)
                                    .foregroundStyle(Color.er.textTertiary)
                            } else {
                                checkmark(draftSet.contains(card.id), partial: false)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isIn)
                    .listRowBackground(Color.er.surface)
                }
            }
        }
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            results = []
            return
        }
        let found = DictionarySearch.search(text, in: context)
        results = found.words + found.phrases + found.patterns
    }

    private func toggle(_ id: String) {
        if draftSet.contains(id) {
            draftSet.remove(id)
            draft.removeAll { $0 == id }
        } else {
            draftSet.insert(id)
            draft.append(id)
        }
    }

    private func checkmark(_ isOn: Bool, partial: Bool) -> some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : (partial ? "minus.circle.fill" : "circle"))
            .font(.title3)
            .foregroundStyle(isOn || partial ? Color.er.primary : Color.er.outlineStrong)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityLabel(isOn ? "已選" : (partial ? "部分已選" : "未選"))
    }
}

#Preview("淺色") {
    @Previewable @State var selection: [String] = []
    CardPickerView(selection: $selection)
        .previewEnvironment()
}

#Preview("深色") {
    @Previewable @State var selection: [String] = ["w:ability"]
    CardPickerView(selection: $selection)
        .previewEnvironment()
        .preferredColorScheme(.dark)
}
