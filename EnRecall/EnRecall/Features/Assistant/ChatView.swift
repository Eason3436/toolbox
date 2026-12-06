import SwiftUI
import SwiftData

/// 助理：像聊天一樣輸入文字、上傳圖片，模型呼叫 App 的工具加單字、整理句型、看學習成效、做 PDF
struct ChatView: View {
    @Environment(ChatSession.self) private var session
    @Environment(\.modelContext) private var context
    @State private var draft = ""
    @State private var images: [Data] = []
    @State private var isScanning = false
    @FocusState private var isFocused: Bool

    /// 「＋」選單裡的常用問題（以前是空白頁輸入框上面那幾列）
    private static let prompts: [QuickPrompt] = [
        QuickPrompt(title: "整理文章裡的句型", prompt: "把這篇文章的句型整理成卡片：\n",
                    systemImage: "text.quote", sendsNow: false),
        QuickPrompt(title: "看看最近背得怎樣", prompt: "我最近背得怎樣？", systemImage: "chart.bar"),
        QuickPrompt(title: "印出最常忘的 30 個字", prompt: "印出最常忘的 30 個字", systemImage: "printer"),
        QuickPrompt(title: "找出常搞混的字", prompt: "我最常答錯、容易搞混的是哪些字？", systemImage: "arrow.triangle.swap"),
    ]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(session.messages) { message in
                        Group {
                            switch message.role {
                            case .user: UserBubble(message: message)
                            case .model: ModelReply(message: message)
                            }
                        }
                        .id(message.id)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    if let progress = session.progress {
                        ProgressLine(text: progress)
                            .id("progress")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, Theme.Spacing.page)
                .padding(.top, 8)
                .animation(.snappy(duration: 0.25), value: session.messages.count)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: session.messages.count) {
                withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: session.progress) {
                withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
        .overlay {
            if session.isEmpty {
                emptyState
                    .transition(.opacity)
            }
        }
        .background {
            Color.er.background.ignoresSafeArea()
        }
        .safeAreaInset(edge: .bottom) {
            InputBar(text: $draft, images: $images, isBusy: session.isBusy, focus: $isFocused,
                     isScanning: $isScanning, prompts: Self.prompts, usePrompt: use, send: send)
                .padding(.horizontal, Theme.Spacing.page)
                .padding(.bottom, 8)
        }
        .navigationTitle("助理")
        .navigationBarTitleDisplayMode(.inline)
        // 不顯示標題，只留兩顆玻璃圓鍵（分頁列已經看得出在助理）
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                modeMenu
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("新對話", systemImage: "square.and.pencil") {
                    withAnimation(.snappy(duration: 0.25)) { session.reset() }
                    draft = ""
                    images = []
                }
                .disabled(session.isEmpty)
                .tint(Color.er.text)
            }
        }
        .sensoryFeedback(.selection, trigger: session.mode)
        .onAppear { session.modelContext = context }
    }

    /// 左上的玻璃圓鍵：目前的模式（指針越高越精準），點開切換、看這次用量
    private var modeMenu: some View {
        Menu {
            Picker("模式", selection: Bindable(session).mode) {
                ForEach(AssistantMode.allCases) { mode in
                    Text(mode == .precise ? "精準（比較慢）" : "一般").tag(mode)
                }
            }
            Section("這次對話用量") {
                Text("輸入 \(session.usage.input.formatted()) tokens")
                Text("快取讀取 \(session.usage.cacheRead.formatted()) tokens")
                Text("快取寫入 \(session.usage.cacheWrite.formatted()) tokens")
                Text("輸出（含思考） \(session.usage.output.formatted()) tokens")
            }
        } label: {
            Image(systemName: session.mode == .precise ? "gauge.with.dots.needle.67percent" : "gauge.with.dots.needle.33percent")
        }
        .tint(Color.er.text)
        .accessibilityLabel("模式與用量")
    }

    /// 空白時：畫面中間一句話。拍照在輸入框右邊的相機，常用問題在＋裡
    private var emptyState: some View {
        Text("有什麼單字想問的嗎？")
            .font(.title3.weight(.bold))
            .foregroundStyle(Color.er.text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, Theme.Spacing.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
    }

    private func use(_ prompt: QuickPrompt) {
        if prompt.sendsNow {
            session.send(text: prompt.prompt)
        } else {
            draft = prompt.prompt
            isFocused = true
        }
    }

    private func send() {
        let text = draft
        let attached = images
        draft = ""
        images = []
        session.send(text: text.isEmpty && !attached.isEmpty ? "把圖片裡的單字加進牌組" : text, images: attached)
    }
}

#Preview("淺色") {
    NavigationStack {
        ChatView()
    }
    .environment(ChatSession(previewMessages: PreviewChat.messages))
    .previewEnvironment()
}

#Preview("深色") {
    NavigationStack {
        ChatView()
    }
    .environment(ChatSession(previewMessages: PreviewChat.messages))
    .previewEnvironment()
    .preferredColorScheme(.dark)
}

#Preview("空白") {
    NavigationStack {
        ChatView()
    }
    .environment(ChatSession())
    .previewEnvironment()
    .preferredColorScheme(.dark)
}

/// 預覽用的對話
enum PreviewChat {
    static var messages: [ChatMessage] {
        let user = ChatMessage(role: .user, text: "把這張的單字加進「第 3 課」")
        let words = WordProposal(deck: "第 3 課", items: [
            .init(word: "absolute", pos: "adj.", zh: "完全的；絕對的", example: "The teacher gave us absolute freedom.",
                  exampleZh: "老師給我們完全的自由。", libraryWordID: "w:absolute"),
            .init(word: "photosynthesis", pos: "n.", zh: "光合作用", example: "Plants make food through photosynthesis.",
                  exampleZh: "植物透過光合作用製造養分。", libraryWordID: nil),
        ], rejected: [], state: .added("已加入 2 個字到〈第 3 課〉"))
        let reply = ChatMessage(role: .model, text: "共 **2** 個字：1 個來自單字庫，1 個是我寫的。\n- absolute\n- photosynthesis",
                                cards: [
                                    ToolCard(kind: .recognition(RecognitionCard(messageID: user.id, transcript: "absolute\nphotosynthesis",
                                                                                imageType: "handwritten", uncertain: ["photosynthesis"]))),
                                    ToolCard(kind: .words(words)),
                                ])
        let ask = ChatMessage(role: .user, text: "我最近背得怎樣？")
        let stats = ChatMessage(role: .model, text: "這 7 天複習了 260 張，答對率 84%。", cards: [
            ToolCard(kind: .learning(LearningCard(title: "學習總覽", numbers: [
                .init(title: "今天複習", value: "42"), .init(title: "答對率", value: "86%"),
                .init(title: "今天到期", value: "35"), .init(title: "連續天數", value: "5"),
            ], daily: [30, 42, 0, 51, 38, 60, 42], words: []))),
        ])
        return [user, reply, ask, stats]
    }
}
