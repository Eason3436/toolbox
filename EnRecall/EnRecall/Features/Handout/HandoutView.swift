import SwiftUI
import SwiftData
import QuickLook
import UIKit

extension HandoutOptions {
    /// 選的牌組存成一行一個 id（舊版只存一個 id，讀起來一樣）
    static func decodeDecks(_ raw: String) -> [String] {
        raw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    static func encodeDecks(_ ids: [String]) -> String {
        ids.joined(separator: "\n")
    }
}

extension HandoutStyle {
    /// 跟著 App 現在的配色：取主色的淺色版本（紙是白的）
    @MainActor static var current: HandoutStyle {
        let color = UIColor(Color.er.primary).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return .ink }
        return HandoutStyle(red: Double(red), green: Double(green), blue: Double(blue))
    }
}

enum HandoutMaker {
    enum Failure: LocalizedError {
        case empty(HandoutRange)
        /// 範圍裡有字，但都印過了
        case allPrinted

        var errorDescription: String? {
            switch self {
            case .empty(.weakest): "還沒有背過的字"
            case .empty(.today): "今天還沒有背過字"
            case .empty(.recent): "最近 7 天沒有背過字"
            case .empty(.deck): "選的牌組沒有字"
            case .allPrinted: "這個範圍的字都印過了，打開「印過的也印」再做一次"
            }
        }
    }

    /// 挑字 → 排版 → PDF，存成暫存檔給預覽、分享、列印；印到的字記進 PrintHistory
    @MainActor
    static func make(_ options: HandoutOptions, context: ModelContext, now: Date = Date(),
                     history: PrintHistory = .shared) async throws -> URL {
        let entries = try HandoutBuilder.entries(options, context: context, now: now, printed: history.printedIDs)
        guard !entries.isEmpty else {
            let anyInRange = try !HandoutBuilder.candidates(options, context: context, now: now).isEmpty
            throw anyInRange ? Failure.allPrinted : Failure.empty(options.range)
        }
        let range = HandoutBuilder.rangeTitle(options, context: context)
        let data = try await render(entries: entries, options: options, rangeTitle: range, now: now)

        let day = now.formatted(.iso8601.year().month().day())
        let name = "單字\(options.kind.title)\(options.paper == .booklet ? "小書" : "")-\(range)-\(day).pdf"
            .replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        history.record(entries.map(\.card.id), at: now)
        return url
    }

    /// 排版 → PDF（助理的 make_pdf 也用這個，字是模型挑的）
    @MainActor
    static func render(entries: [HandoutEntry], options: HandoutOptions, rangeTitle: String, now: Date = Date()) async throws -> Data {
        let html = HandoutHTML.document(entries: entries, options: options, rangeTitle: rangeTitle, date: now, style: .current)
        var footer = rangeTitle
        if options.kind == .notes { footer += " · \(options.amount.title)份量" }
        if options.kind == .test { footer += " · \(options.direction.title)" }
        guard options.paper == .booklet else {
            return try await PDFRenderer.render(html: html, footer: footer)
        }
        let pages = try await PDFRenderer.render(html: html, footer: footer, paper: PDFRenderer.a5)
        return try BookletImposer.impose(pages)
    }
}

/// 系統列印：小書是 A4 橫、雙面短邊翻頁（對折後頁序才對）
@MainActor
enum HandoutPrinter {
    static func show(_ url: URL, booklet: Bool) {
        let info = UIPrintInfo.printInfo()
        info.jobName = url.deletingPathExtension().lastPathComponent
        info.outputType = .general
        info.orientation = booklet ? .landscape : .portrait
        info.duplex = booklet ? .shortEdge : .none
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printingItem = url
        _ = controller.present(animated: true, completionHandler: nil)
    }
}

/// 單字 PDF：選用途、範圍（可以選好幾個牌組）、字數；印過的字預設跳過。做好直接預覽，可以分享或列印
struct HandoutView: View {
    /// 從牌組打開：範圍預設是這個牌組
    var presetDeckID: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(StudySummaryCache.self) private var cache
    @Query(sort: \Deck.sortIndex) private var decks: [Deck]

    @AppStorage(SettingsKey.handoutKind) private var kind = HandoutKind.notes
    @AppStorage(SettingsKey.handoutRange) private var range = HandoutRange.weakest
    @AppStorage(SettingsKey.handoutDeck) private var deckRaw = ""
    @AppStorage(SettingsKey.handoutCount) private var count = 30
    @AppStorage(SettingsKey.handoutAmount) private var amount = HandoutAmount.standard
    @AppStorage(SettingsKey.handoutDirection) private var direction = HandoutDirection.zhToEn
    @AppStorage(SettingsKey.handoutPaper) private var paper = HandoutPaper.a4
    /// 每次打開都是關的：要特別選才會印到印過的字
    @State private var includePrinted = false

    @State private var history = PrintHistory.shared
    @State private var tally = HandoutTally()
    @State private var isMaking = false
    @State private var message: String?
    @State private var previewURL: URL?
    @State private var isConfirmingReset = false

    private static let quickCounts = [20, 30, 50, 100]

    private var deckIDs: [String] { HandoutOptions.decodeDecks(deckRaw) }

    private var options: HandoutOptions {
        HandoutOptions(kind: kind, range: range, deckIDs: deckIDs, count: count,
                       amount: amount, direction: direction, includePrinted: includePrinted, paper: paper)
    }

    /// 重算「這次印幾個」的時機：設定或印過紀錄變了
    private struct TallyKey: Equatable {
        let options: HandoutOptions
        let printed: Int
        let deckCount: Int
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.stack) {
                    kindSection
                    rangeSection
                    countSection
                    formatSection
                    paperSection
                    printedSection

                    if let message {
                        EmptyLine(message)
                    }
                }
                .padding(.horizontal, Theme.Spacing.page)
                .padding(.bottom, 24)
            }
            .erPageBackground()
            .safeAreaInset(edge: .bottom) {
                makeButton
            }
            .navigationTitle("單字 PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("關閉", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .quickLookPreview($previewURL)
        .sensoryFeedback(.success, trigger: previewURL) { _, new in new != nil }
        .sensoryFeedback(.selection, trigger: kind)
        .sensoryFeedback(.selection, trigger: range)
        .onAppear {
            if let presetDeckID {
                range = .deck
                deckRaw = HandoutOptions.encodeDecks([presetDeckID])
            } else {
                // 刪掉的牌組拿掉；一個都沒選就先選第一個
                let kept = deckIDs.filter { id in decks.contains { $0.id == id } }
                deckRaw = HandoutOptions.encodeDecks(kept.isEmpty ? decks.prefix(1).map(\.id) : kept)
            }
            count = min(max(count, HandoutOptions.countRange.lowerBound), HandoutOptions.countRange.upperBound)
        }
        .task(id: TallyKey(options: options, printed: history.count, deckCount: decks.count)) {
            tally = (try? HandoutBuilder.tally(options, context: context, printed: history.printedIDs)) ?? HandoutTally()
        }
        .onChange(of: options) { message = nil }
        .confirmationDialog("全部當成沒印過？", isPresented: $isConfirmingReset, titleVisibility: .visible) {
            Button("清除 \(history.count.formatted()) 個字的紀錄", role: .destructive) {
                withAnimation(.snappy(duration: 0.25)) { history.reset() }
            }
        } message: {
            Text("之後每個字都可能再印一次。這個動作不能復原。")
        }
    }

    // MARK: 用途

    private var kindSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "用途")
            VStack(spacing: 0) {
                ForEach(HandoutKind.allCases) { option in
                    OptionRow(title: option.title, subtitle: option.subtitle, isSelected: option == kind) {
                        kind = option
                    }
                    if option != HandoutKind.allCases.last {
                        Divider().overlay(Color.er.outline).padding(.leading, Theme.Spacing.card)
                    }
                }
            }
            .erCard(padding: 0)
        }
    }

    // MARK: 範圍

    private var rangeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "範圍", trailing: "\(tally.matched.formatted()) 個字")
            Picker("範圍", selection: $range) {
                ForEach(HandoutRange.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if range == .deck {
                deckList
                    .transition(.opacity)
            } else {
                Text(range == .weakest ? "背過的字，記得的機率低的先印" : "這段時間複習過的字，記得的機率低的先印")
                    .font(.caption)
                    .foregroundStyle(Color.er.textSecondary)
                    .padding(.horizontal, 4)
            }
        }
        .animation(.snappy(duration: 0.25), value: range)
    }

    /// 可以選好幾個牌組，照牌組的順序印
    private var deckList: some View {
        VStack(spacing: 0) {
            ForEach(decks) { deck in
                let isOn = deckIDs.contains(deck.id)
                if deck.id != decks.first?.id {
                    Divider().overlay(Color.er.outline).padding(.leading, 52)
                }
                Button {
                    toggle(deck)
                } label: {
                    HStack(spacing: Theme.Spacing.row) {
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isOn ? Color.er.primary : Color.er.outlineStrong)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 24)
                        Text(deck.name)
                            .font(.body)
                            .foregroundStyle(Color.er.text)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(cache.counts(of: deck).total.formatted()) 字")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(Color.er.textSecondary)
                    }
                    .padding(.horizontal, Theme.Spacing.card)
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .erCard(padding: 0)
        .sensoryFeedback(.selection, trigger: deckRaw)
    }

    private func toggle(_ deck: Deck) {
        var ids = deckIDs
        if let index = ids.firstIndex(of: deck.id) {
            ids.remove(at: index)
        } else {
            ids.append(deck.id)
        }
        deckRaw = HandoutOptions.encodeDecks(ids)
    }

    // MARK: 字數

    private var countSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "字數")
            VStack(alignment: .leading, spacing: 12) {
                Stepper(value: $count, in: HandoutOptions.countRange, step: 5) {
                    Text("最多 \(count.formatted()) 個字")
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.er.text)
                        .contentTransition(.numericText(value: Double(count)))
                }
                HStack(spacing: 8) {
                    ForEach(Self.quickCounts, id: \.self) { value in
                        Button {
                            withAnimation(.snappy(duration: 0.2)) { count = value }
                        } label: {
                            Text(value.formatted())
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, minHeight: 30)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(count == value ? Color.er.primary : Color.er.textSecondary)
                    }
                }
            }
            .erCard()
            .sensoryFeedback(.selection, trigger: count)
        }
    }

    // MARK: 份量、方向

    @ViewBuilder
    private var formatSection: some View {
        switch kind {
        case .notes:
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "份量")
                Picker("份量", selection: $amount) {
                    ForEach(HandoutAmount.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        case .test:
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "方向")
                Picker("方向", selection: $direction) {
                    ForEach(HandoutDirection.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        case .sheet:
            EmptyView()
        }
    }

    // MARK: 紙張

    private var paperSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "紙張")
            Picker("紙張", selection: $paper) {
                ForEach(HandoutPaper.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text(paper == .booklet
                 ? "A4 橫印、雙面短邊翻頁，整疊對折就是一本 A5 小書，頁序已經排好；字排得比較密，一頁放得下更多字。用右下角的印表機鍵列印會自動設好雙面"
                 : "一般 A4 直印")
                .font(.caption)
                .foregroundStyle(Color.er.textSecondary)
                .padding(.horizontal, 4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .sensoryFeedback(.selection, trigger: paper)
    }

    // MARK: 印過的字

    private var printedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "印過的字")
            VStack(alignment: .leading, spacing: 0) {
                Toggle(isOn: $includePrinted.animation(.snappy(duration: 0.25))) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("印過的也印")
                            .font(.body)
                            .foregroundStyle(Color.er.text)
                        Text(tally.printed > 0
                             ? "這個範圍有 \(tally.printed.formatted()) 個字印過了，\(includePrinted ? "這次也會印" : "這次跳過")"
                             : "這個範圍的字都還沒印過")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(Color.er.textSecondary)
                    }
                }
                .tint(Color.er.primary)
                .padding(Theme.Spacing.card)

                if history.lastBatchCount > 0 {
                    Divider().overlay(Color.er.outline).padding(.leading, Theme.Spacing.card)
                    HStack(spacing: Theme.Spacing.row) {
                        Text("上次做的 \(history.lastBatchCount.formatted()) 個字記成印過了")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Color.er.textSecondary)
                        Spacer(minLength: 8)
                        Button("沒印，取消") {
                            withAnimation(.snappy(duration: 0.25)) { history.undoLast() }
                        }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                        .tint(Color.er.primary)
                    }
                    .padding(.horizontal, Theme.Spacing.card)
                    .padding(.vertical, 12)
                    .transition(.opacity)
                }

                if history.count > 0 {
                    Divider().overlay(Color.er.outline).padding(.leading, Theme.Spacing.card)
                    Button("全部當成沒印過（\(history.count.formatted()) 個字）", role: .destructive) {
                        isConfirmingReset = true
                    }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                    .padding(.horizontal, Theme.Spacing.card)
                    .padding(.vertical, 12)
                }
            }
            .erCard(padding: 0)
        }
    }

    // MARK: 產生

    private var makeButton: some View {
        VStack(spacing: 6) {
            Text(summaryText)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Color.er.textSecondary)
                .contentTransition(.numericText())
            HStack(spacing: 10) {
                Button {
                    make(thenPrint: false)
                } label: {
                    HStack(spacing: 8) {
                        if isMaking { ProgressView().tint(Color.er.onPrimary) }
                        Text(isMaking ? "製作中" : "產生 PDF")
                    }
                    .font(.headline)
                    .foregroundStyle(Color.er.onPrimary)
                    .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.glassProminent)
                .tint(Color.er.primary)

                Button {
                    make(thenPrint: true)
                } label: {
                    Image(systemName: "printer")
                        .font(.headline)
                        .frame(width: 50, height: 50)
                }
                .buttonStyle(.glass)
                .accessibilityLabel(paper == .booklet ? "直接列印（雙面短邊翻頁）" : "直接列印")
            }
            .disabled(isMaking || tally.willPrint == 0)
        }
        .padding(.horizontal, Theme.Spacing.page)
        .padding(.bottom, 8)
        .animation(.snappy(duration: 0.25), value: tally)
    }

    private var summaryText: String {
        if range == .deck && deckIDs.isEmpty { return "先選要印的牌組" }
        if tally.matched == 0 { return "這個範圍沒有字" }
        if tally.willPrint == 0 { return "這個範圍的字都印過了" }
        var text = "這次印 \(tally.willPrint.formatted()) 個字"
        if !includePrinted && tally.printed > 0 { text += "（跳過印過的 \(tally.printed.formatted()) 個）" }
        return text
    }

    /// 產生後預覽（可以分享、列印），或直接開列印（小書會自動設好雙面短邊翻頁）
    private func make(thenPrint: Bool) {
        let options = self.options
        isMaking = true
        message = nil
        Task {
            do {
                let url = try await HandoutMaker.make(options, context: context, history: history)
                if thenPrint {
                    HandoutPrinter.show(url, booklet: options.paper == .booklet)
                } else {
                    previewURL = url
                }
            } catch {
                message = error.localizedDescription
            }
            isMaking = false
        }
    }
}

private struct OptionRow: View {
    let title: String
    let subtitle: String
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: Theme.Spacing.row) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.er.text)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Color.er.textSecondary)
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.er.primary : Color.er.outlineStrong)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(Theme.Spacing.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#Preview("淺色") {
    HandoutView()
        .previewEnvironment()
}

#Preview("深色") {
    HandoutView(presetDeckID: "custom:preview")
        .previewEnvironment()
        .preferredColorScheme(.dark)
}
