import SwiftUI

/// 追問：對某天、某堂課或最近幾天的逐字稿提問。版面跟 EnRecall 的助理一樣：
/// 上面一層主色漸層、空白時中間一句話、輸入框上面一排可以橫滑的建議、玻璃輸入列。
struct AskView: View {
    let initialScope: AskScope
    @Environment(RecapStore.self) private var store
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var scope: AskScope?
    @State private var question = ""
    @State private var turns: [Turn] = []
    @State private var asking = false
    @FocusState private var focused: Bool

    struct Turn: Identifiable {
        let id = UUID()
        let question: String
        var answer: String?
        var sources: [Passage] = []
        var error: String?
    }

    private struct Suggestion: Identifiable {
        /// 粗體那行（動作）
        let title: String
        /// 下面那行
        let detail: String
        let prompt: String
        var id: String { title + detail }
    }

    private var currentScope: AskScope { scope ?? initialScope }
    private var isEmpty: Bool { turns.isEmpty }
    private var canChangeScope: Bool {
        if case .lecture = initialScope { return false }
        return true
    }

    private var suggestions: [Suggestion] {
        switch currentScope {
        case .lecture:
            return [
                Suggestion(title: "整理", detail: "這堂課的重點", prompt: "這堂課的重點是什麼？"),
                Suggestion(title: "找出", detail: "作業和考試", prompt: "老師有提到作業、報告或考試嗎？什麼時候要交、考什麼？"),
                Suggestion(title: "解釋", detail: "老師講的專有名詞", prompt: "老師講到哪些專有名詞？分別是什麼意思？"),
                Suggestion(title: "老師", detail: "問了哪些問題", prompt: "老師在課堂上問了哪些問題？答案是什麼？"),
            ]
        case .day(let key):
            let when = key == DayKey.key(for: .now) ? "今天" : "那天"
            return [
                Suggestion(title: "看看", detail: "\(when)聊了什麼", prompt: "\(when)主要聊了哪些事？"),
                Suggestion(title: "找出", detail: "待辦和約定", prompt: "\(when)有提到哪些要做的事，或跟別人約好的事？"),
                Suggestion(title: "誰", detail: "提到了時間地點", prompt: "\(when)有人提到什麼時間、地點嗎？"),
                Suggestion(title: "整理", detail: "上課講的重點", prompt: "\(when)上課講了哪些重點？"),
            ]
        case .recent:
            return [
                Suggestion(title: "看看", detail: "這幾天聊了什麼", prompt: "這幾天主要聊了哪些事？"),
                Suggestion(title: "找出", detail: "還沒做的事", prompt: "這幾天有提到哪些要做的事或約定？"),
                Suggestion(title: "整理", detail: "各科上課重點", prompt: "這幾天各科上課講了哪些重點？"),
                Suggestion(title: "找出", detail: "作業和考試", prompt: "這幾天有提到哪些作業、報告或考試？什麼時候？"),
            ]
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(turns) { turn in
                        TurnView(turn: turn, canRetry: !asking) { retry(turn.id) }
                            .id(turn.id)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    if asking {
                        HStack(spacing: 8) {
                            ThinkingIndicator(activity: .searching)
                            Text("從逐字稿裡找…").font(.subheadline).foregroundStyle(Theme.sub)
                        }
                        .padding(.horizontal, 4)
                        .id("progress")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .animation(.snappy(duration: 0.25), value: turns.count)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .onChange(of: turns.count) {
                withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: asking) {
                withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
        .overlay {
            if isEmpty {
                emptyState
                    .transition(.opacity)
            }
        }
        .background {
            AskBackground(isEmpty: isEmpty)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                if isEmpty {
                    suggestionStrip
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                inputBar
                    .padding(.horizontal, 16)
            }
            .padding(.bottom, 8)
            .animation(.snappy(duration: 0.25), value: isEmpty)
        }
        .navigationTitle("追問")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                titleMenu
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("新對話", systemImage: "square.and.pencil") {
                    withAnimation(.snappy(duration: 0.25)) { turns = [] }
                    question = ""
                }
                .disabled(isEmpty || asking)
            }
        }
        .sensoryFeedback(.selection, trigger: currentScope)
    }

    // MARK: 標題

    /// 標題：點開切換範圍（課堂只問這堂課，不能切）
    @ViewBuilder
    private var titleMenu: some View {
        if canChangeScope {
            Menu {
                scopePicker
            } label: {
                HStack(spacing: 4) {
                    Text(currentScope.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.sub)
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel("追問範圍：\(currentScope.title)")
        } else {
            Text("追問這堂課").font(.headline)
        }
    }

    private var scopePicker: some View {
        Picker("範圍", selection: Binding(get: { currentScope }, set: { scope = $0 })) {
            Text(initialScope.title).tag(initialScope)
            if initialScope != .recent(7) { Text(AskScope.recent(7).title).tag(AskScope.recent(7)) }
            Text(AskScope.recent(30).title).tag(AskScope.recent(30))
        }
    }

    // MARK: 空白

    /// 空白時畫面中間：一句話＋範圍
    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("想問什麼？")
                .font(.title2.weight(.bold))
            Text("從\(currentScope.title)的逐字稿找出相關段落，\n用 \(AIConfig.engineName) 回答，附上是幾點講的")
                .font(.subheadline)
                .foregroundStyle(Theme.sub)
                .multilineTextAlignment(.center)
            if canChangeScope {
                Menu {
                    scopePicker
                } label: {
                    Label(currentScope.title, systemImage: "calendar")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .contentShape(Capsule())
                }
                .modifier(AskGlass(shape: Capsule(), solid: reduceTransparency))
                .padding(.top, 10)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 往上一點，避開下面的建議和輸入框
        .padding(.bottom, 60)
    }

    /// 輸入框上面一排可以橫滑的建議
    private var suggestionStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(suggestions) { suggestion in
                    Button {
                        send(suggestion.prompt)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(suggestion.title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            Text(suggestion.detail)
                                .font(.subheadline)
                                .foregroundStyle(Theme.sub)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(minWidth: 112, alignment: .leading)
                        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .modifier(AskGlass(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), solid: reduceTransparency))
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    // MARK: 輸入列

    private var canSend: Bool {
        !asking && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField(isEmpty ? "問問錄音裡講過的事" : "接著問…", text: $question, axis: .vertical)
                .lineLimit(1...5)
                .focused($focused)
                .padding(.vertical, 14)
                .padding(.leading, 18)

            Button {
                send(question)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.body.weight(.bold))
                    .foregroundStyle(canSend ? Theme.onAccent : Theme.sub)
                    .frame(width: 38, height: 38)
                    .background(canSend ? Theme.accent : Theme.track, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(6)
            .disabled(!canSend)
            .animation(.snappy(duration: 0.2), value: canSend)
            .accessibilityLabel("送出")
        }
        .modifier(AskGlass(shape: RoundedRectangle(cornerRadius: 25, style: .continuous), solid: reduceTransparency))
    }

    // MARK: 送出

    private func send(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !asking else { return }
        question = ""
        Haptics.tap()
        withAnimation(.snappy(duration: 0.25)) { turns.append(Turn(question: q)) }
        run(turns.count - 1)
    }

    private func retry(_ id: UUID) {
        guard !asking, let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].error = nil
        run(index)
    }

    private func run(_ index: Int) {
        let q = turns[index].question
        let previous = turns[..<index].last.flatMap { t in t.answer.map { (q: t.question, a: $0) } }
        let id = turns[index].id
        asking = true
        let passages = AskService.passages(for: currentScope, store: store)
        Task {
            defer { asking = false }
            do {
                let result = try await AskService.ask(q, passages: passages, previous: previous)
                guard let i = turns.firstIndex(where: { $0.id == id }) else { return }
                turns[i].answer = result.answer
                turns[i].sources = result.sources
                Haptics.success()
            } catch {
                guard let i = turns.firstIndex(where: { $0.id == id }) else { return }
                turns[i].error = Summarizer.describe(error)
                Haptics.error()
            }
        }
    }
}

/// 追問頁背景：上面一層主色漸層，往下淡到頁面底色；開始對話後變淡，訊息才好讀
private struct AskBackground: View {
    let isEmpty: Bool

    var body: some View {
        ZStack {
            Theme.bg
            LinearGradient(stops: [
                .init(color: Theme.accent.opacity(isEmpty ? 0.40 : 0.14), location: 0),
                .init(color: Theme.accent.opacity(isEmpty ? 0.14 : 0.04), location: 0.4),
                .init(color: Theme.accent.opacity(0), location: 0.7),
            ], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Theme.lecture.opacity(isEmpty ? 0.14 : 0.04), Theme.lecture.opacity(0)],
                           center: .topTrailing, startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.35), value: isEmpty)
    }
}

/// 控制層用 Liquid Glass；「降低透明度」打開時改成實心底
private struct AskGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    let solid: Bool

    func body(content: Content) -> some View {
        if solid {
            content
                .background(Theme.card, in: shape)
                .overlay(shape.strokeBorder(Theme.track))
        } else {
            content.glassEffect(.regular.interactive(), in: shape)
        }
    }
}

private struct TurnView: View {
    let turn: AskView.Turn
    let canRetry: Bool
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 問題：靠 trailing、主色底
            Text(turn.question)
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)

            // 回答：靠 leading、卡片底，下面接出處
            if let answer = turn.answer {
                VStack(alignment: .leading, spacing: 12) {
                    AnswerText(text: answer)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.track))
                    if !turn.sources.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("出處").font(.caption.weight(.semibold)).foregroundStyle(Theme.sub)
                                .padding(.leading, 4)
                            ForEach(turn.sources) { source in
                                SourceRow(passage: source)
                            }
                        }
                    }
                }
                .padding(.trailing, 24)
            } else if let error = turn.error {
                HStack(spacing: 10) {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(Theme.sub)
                    Spacer(minLength: 0)
                    Button("重試", action: retry)
                        .buttonStyle(.bordered)
                        .disabled(!canRetry)
                }
                .padding(.horizontal, 4)
            }
        }
    }
}

/// 回答：粗體、斜體用系統的 Markdown；條列前面的「-」換成圓點
private struct AnswerText: View {
    let text: String

    var body: some View {
        Text(attributed)
            .textSelection(.enabled)
    }

    private var attributed: AttributedString {
        let cleaned = text.components(separatedBy: "\n").map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") { return "• " + trimmed.dropFirst(2) }
            if trimmed.hasPrefix("#") { return "**" + trimmed.drop(while: { $0 == "#" || $0 == " " }) + "**" }
            return line
        }.joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: cleaned, options: options)) ?? AttributedString(text)
    }
}

private struct SourceRow: View {
    let passage: Passage

    var body: some View {
        Group {
            if let route = passage.segmentRoute {
                NavigationLink(value: route) { content }
            } else if let id = passage.lectureID {
                NavigationLink(value: LectureRoute(id: id)) { content }
            } else {
                content
            }
        }
        .buttonStyle(.plain)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(passage.label).font(.caption.monospacedDigit()).foregroundStyle(Theme.accent)
            Text(passage.text).font(.footnote).foregroundStyle(Theme.sub).lineLimit(4)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card.opacity(0.7), in: .rect(cornerRadius: 14))
    }
}
