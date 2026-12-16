import AppIntents
import SwiftUI
import UniformTypeIdentifiers
import Translation

/// 課堂分頁：上課中顯示即時字幕，否則顯示開始畫面（過去的課在紀錄頁）。
struct LectureHomeView: View {
    @Environment(RecordingController.self) private var recorder
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.lecturePath) {
            Group {
                if recorder.mode == .lecture, recorder.isActive, let session = recorder.lecture {
                    LectureLiveView(session: session)
                        .userActivity(SiriScreen.lectureActivity) { activity in
                            activity.title = session.lecture.displayTitle
                            activity.appEntityIdentifier = EntityIdentifier(for: LectureEntity.self, identifier: session.lecture.id)
                        }
                } else {
                    LectureStartView()
                }
            }
            .animation(.smooth, value: recorder.isActive)
            .navigationDestinations()
        }
    }
}

struct TargetLanguage: Identifiable, Hashable {
    let id: String
    let name: String
    static let all = [
        TargetLanguage(id: "zh-Hant-TW", name: "繁體中文"),
        TargetLanguage(id: "zh-Hans-CN", name: "簡體中文"),
        TargetLanguage(id: "en-US", name: "英文"),
        TargetLanguage(id: "ja-JP", name: "日文"),
    ]
}

struct LectureStartView: View {
    @Environment(RecordingController.self) private var recorder
    @Environment(AppSettings.self) private var settings
    @Environment(RecapStore.self) private var store
    @State private var locales: [Locale] = []
    @State private var translationStatus: LanguageAvailability.Status?
    @State private var downloadConfig: TranslationSession.Configuration?
    @State private var error: String?
    @State private var starting = false
    @State private var importing = false
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var settings = settings
        List {
            Section {
                heroCard
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                if recorder.isActive, recorder.mode == .allDay {
                    Label("目前在全天錄音，開始上課會先停止全天錄音。", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            .animation(.smooth, value: error)
            todaySection
            Section {
                Toggle(isOn: foreignBinding.animation(.smooth)) {
                    Label("非中文授課", systemImage: "character.bubble")
                }
                if isForeign {
                    Picker("上課語言", selection: $settings.lectureSourceLocale) {
                        if locales.isEmpty { Text(settings.lectureSourceLocale).tag(settings.lectureSourceLocale) }
                        ForEach(locales.filter { !$0.identifier.hasPrefix("zh") }, id: \.identifier) { locale in
                            Text(SpeechSupport.displayName(locale)).tag(locale.identifier)
                        }
                    }
                    Picker("翻譯成", selection: $settings.translationTarget) {
                        ForEach(TargetLanguage.all) { Text($0.name).tag($0.id) }
                    }
                    translationRow
                }
            } header: {
                Text("語言")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(isForeign ? "上課時即時顯示字幕和翻譯。" : "中文課只錄音，下課後才轉文字並由 \(AIConfig.engineName) 整理，比較省電。")
                    if let entry = currentEntry {
                        Text("課表上的「\(entry.title)」預設\(entry.subject == .english ? "開" : "不開")即時字幕；在這裡切換只影響今天這一節。")
                    }
                }
            }
            .listRowBackground(Theme.card)
            Section {
                Button { importing = true } label: {
                    Label("匯入錄音檔整理", systemImage: "waveform.badge.plus")
                }
                NavigationLink {
                    TimetableView()
                } label: {
                    LabeledContent {
                        Text(settings.timetable.isEmpty ? "未設定" : "\(settings.timetable.count) 節")
                    } label: {
                        Label("課表", systemImage: "tablecells")
                    }
                }
            } header: {
                Text("更多")
            } footer: {
                Text("語音備忘錄或其他錄音也能匯進來整理。過去的課在「紀錄 → 課堂」。")
            }
            .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle("課堂模式")
        .sheet(isPresented: $importing) {
            ImportAudioView { id in router.lecturePath.append(LectureRoute(id: id)) }
        }
        .sensoryFeedback(.selection, trigger: settings.lectureSourceLocale)
        .sensoryFeedback(.selection, trigger: settings.translationTarget)
        .sensoryFeedback(.selection, trigger: isForeign)
        .task {
            locales = await SpeechSupport.supportedLocales().sorted { $0.identifier < $1.identifier }
            await refreshStatus()
        }
        .onChange(of: settings.lectureSourceLocale) { Task { await refreshStatus() } }
        .onChange(of: settings.translationTarget) { Task { await refreshStatus() } }
        .translationTask(downloadConfig) { session in
            do {
                try await session.prepareTranslation()
            } catch {
                self.error = "翻譯語言下載失敗：\(error.localizedDescription)"
            }
            await refreshStatus()
        }
    }

    /// 頂部大卡：現在這節課（或下一節）＋開始按鈕
    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: currentEntry?.subject.symbol ?? "graduationcap")
                    .font(.title2)
                    .frame(width: 48, height: 48)
                    .glassEffect(.regular.tint(.accentColor.opacity(0.25)), in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text(currentEntry == nil ? "隨堂錄音" : "現在這節")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(currentEntry?.title ?? "科目下課後自動判斷")
                        .font(.title3.bold())
                    if let entry = currentEntry {
                        Text(entry.timeText + (isForeign ? "・即時字幕" : "・下課後整理"))
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if let next = settings.timetableNext() {
                        Text("下一節 \(next.title)・\(TimetableEntry.hm(next.startMinute))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            Button {
                start()
            } label: {
                HStack {
                    Spacer()
                    if starting { ProgressView() } else { Label("開始上課", systemImage: "record.circle").font(.headline) }
                    Spacer()
                }
                .padding(.vertical, 8)
                .animation(.smooth(duration: 0.2), value: starting)
            }
            .buttonStyle(.glassProminent)
            .disabled(starting)
        }
        .padding(16)
        .background(Theme.card, in: .rect(cornerRadius: 24))
    }

    @ViewBuilder
    private var todaySection: some View {
        let today = settings.timetableToday()
        if !today.isEmpty {
            Section("今天的課") {
                ForEach(today) { entry in
                    HStack(spacing: 12) {
                        Image(systemName: entry.subject.symbol)
                            .foregroundStyle(entry.id == currentEntry?.id ? Color.accentColor : .secondary)
                            .frame(width: 24)
                        Text(entry.title)
                            .fontWeight(entry.id == currentEntry?.id ? .semibold : .regular)
                        Spacer()
                        Text(entry.timeText).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .opacity(isPast(entry) ? 0.45 : 1)
                }
            }
            .listRowBackground(Theme.card)
        }
    }

    private func isPast(_ entry: TimetableEntry) -> Bool {
        let c = Calendar.current
        let minute = c.component(.hour, from: .now) * 60 + c.component(.minute, from: .now)
        return entry.endMinute < minute
    }

    /// 現在課表上的那節課
    private var currentEntry: TimetableEntry? { settings.timetableEntry() }

    /// 課表上是英文課就自動開即時字幕；沒有課表時看開關
    private var isForeign: Bool { settings.lectureIsForeign(entry: currentEntry) }

    private var foreignBinding: Binding<Bool> {
        Binding { isForeign } set: { settings.setLectureForeign($0, entry: currentEntry) }
    }

    @ViewBuilder
    private var subjectRow: some View {
        if let entry = currentEntry {
            Label("依課表：\(entry.title)（\(entry.timeText)）", systemImage: entry.subject.symbol)
        } else {
            Label("科目：下課後由 AI 自動判斷", systemImage: "wand.and.stars")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var translationRow: some View {
        switch translationStatus {
        case .installed:
            Label("翻譯語言已下載，可離線即時翻譯", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.footnote)
        case .supported:
            VStack(alignment: .leading, spacing: 6) {
                Label("要先下載翻譯語言（只需一次），不然會改用 Apple Intelligence 翻譯，比較慢。", systemImage: "arrow.down.circle")
                    .font(.footnote).foregroundStyle(.orange)
                Button("下載翻譯語言") {
                    downloadConfig = TranslationSession.Configuration(
                        source: Locale(identifier: settings.lectureSourceLocale).language,
                        target: Locale.Language(identifier: settings.translationTarget)
                    )
                }
            }
        case .unsupported:
            Label("系統翻譯不支援這組語言，會改用 Apple Intelligence 翻譯。", systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(.orange)
        default:
            EmptyView()
        }
    }

    private func refreshStatus() async {
        translationStatus = await TranslationSupport.status(sourceLocale: settings.lectureSourceLocale, target: settings.translationTarget)
    }

    private func start() {
        error = nil
        starting = true
        Task {
            defer { starting = false }
            do {
                try await recorder.start(mode: .lecture, source: .manual)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// 上課中：「閱讀」中文翻譯為主、可往回看；「字幕」深色底大字，只顯示最新幾句。上方切換，預設在設定 → 外觀。
struct LectureLiveView: View {
    let session: LectureSession
    @Environment(RecordingController.self) private var recorder
    @Environment(Router.self) private var router
    @Environment(QuickRecap.self) private var quick
    @Environment(AppSettings.self) private var settings
    @Environment(ThemeStore.self) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var follow = true
    @State private var chosenMode: LectureDisplayMode?
    /// 一段時間沒碰螢幕就進專注畫面：藏起導覽列、分頁列和控制列，只留字幕和摘要鍵，純黑底省電
    @State private var dimmed = false
    @State private var wakeToken = 0
    private static let dimAfter: Duration = .seconds(15)

    private var noTranslation: Bool { session.translatorName == "不需翻譯" }
    private var showSource: Bool { settings.lectureShowSource || noTranslation }
    private var mode: LectureDisplayMode { chosenMode ?? theme.lectureMode }
    private var isCaptions: Bool { mode == .captions && session.isLive }

    var body: some View {
        @Bindable var settings = settings
        Group {
            if !session.isLive {
                recordOnly
            } else if mode == .captions {
                captions
            } else {
                reading
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) {
            if dimmed { focusControls } else { controls }
        }
        .background(dimmed ? Theme.oled : Theme.bg)
        .environment(\.colorScheme, isCaptions || dimmed ? .dark : colorScheme)
        .toolbarColorScheme(isCaptions ? .dark : nil, for: .navigationBar)
        .toolbar(dimmed ? .hidden : .visible, for: .navigationBar)
        .toolbar(dimmed ? .hidden : .visible, for: .tabBar)
        .statusBarHidden(dimmed)
        // 碰一下螢幕就把控制項叫回來
        .simultaneousGesture(TapGesture().onEnded { wake() })
        .task(id: wakeToken) {
            guard session.isLive else { return }
            try? await Task.sleep(for: Self.dimAfter)
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.6)) { dimmed = true }
        }
        // 即時字幕時螢幕不要自動熄掉
        .onAppear { UIApplication.shared.isIdleTimerDisabled = session.isLive }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: session.isLive) { _, live in UIApplication.shared.isIdleTimerDisabled = live }
        .animation(.smooth, value: mode)
        .sensoryFeedback(.selection, trigger: mode)
        .navigationTitle(session.lecture.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if session.isLive {
                ToolbarItem(placement: .principal) {
                    Picker("顯示方式", selection: Binding { mode } set: { chosenMode = $0 }) {
                        ForEach(LectureDisplayMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("顯示原文", isOn: $settings.lectureShowSource)
                    Toggle("自動捲到最新", isOn: $follow)
                } label: {
                    Image(systemName: "textformat")
                }
                .accessibilityLabel("文字設定")
            }
        }
    }

    // MARK: 閱讀

    private var reading: some View {
        let lines = session.lecture.lines
        let currentID = session.volatileText.isEmpty ? lines.last?.id : nil
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(lines) { line in
                        ReadingLine(line: line, showSource: showSource, sourceIsMain: noTranslation, current: line.id == currentID)
                            .id(line.id)
                    }
                    if !session.volatileText.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            if noTranslation {
                                Text(session.volatileText).font(ReadingLine.currentFont)
                            } else {
                                if !session.volatileTranslation.isEmpty {
                                    Text(session.volatileTranslation).font(ReadingLine.currentFont)
                                }
                                if showSource || session.volatileTranslation.isEmpty {
                                    Text(session.volatileText).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if lines.isEmpty && session.volatileText.isEmpty {
                        ContentUnavailableView("正在聽…", systemImage: "ear", description: Text("老師開始說話後，原文和翻譯會出現在這裡。第一次使用某個語言時要先下載語音模型。"))
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { wake() }
            }
            .onChange(of: lines.count) {
                if follow { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
            .onChange(of: session.volatileText) {
                if follow { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    // MARK: 字幕

    private var captions: some View {
        let hasVolatile = !session.volatileText.isEmpty
        let recent = Array(session.lecture.lines.suffix(hasVolatile ? 2 : 3))
        return VStack(alignment: .leading, spacing: 22) {
            Spacer(minLength: 0)
            ForEach(Array(recent.enumerated()), id: \.element.id) { index, line in
                let fromEnd = recent.count - 1 - index
                CaptionLine(source: line.source, translation: line.translation,
                            showSource: showSource, sourceIsMain: noTranslation,
                            emphasis: hasVolatile ? max(0, 1 - fromEnd) : 2 - min(2, fromEnd))
            }
            if hasVolatile {
                CaptionLine(source: session.volatileText, translation: session.volatileTranslation,
                            showSource: showSource, sourceIsMain: noTranslation, emphasis: 2)
            }
            if recent.isEmpty && !hasVolatile {
                Text("正在聽…").font(.title2.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .animation(.smooth, value: session.lecture.lines.count)
    }

    // MARK: 只錄音（中文課）

    private var recordOnly: some View {
        ContentUnavailableView {
            Label(session.lecture.subject.map { $0 == .general ? "錄音中" : "\($0.title)課錄音中" } ?? "錄音中", systemImage: "waveform")
        } description: {
            Text("中文課只錄音，比較省電。下課後會轉成文字，並整理上課重點、摘要和老師提醒的事項。")
        }
    }

    // MARK: 下方控制列

    private var isHeld: Bool { recorder.state == .interrupted || recorder.state == .paused }

    private func wake() {
        if dimmed { withAnimation(.smooth(duration: 0.3)) { dimmed = false } }
        wakeToken += 1
    }

    /// 專注畫面只留摘要鍵
    private var focusControls: some View {
        HStack {
            Spacer()
            Button {
                Haptics.tap()
                router.showQuickRecap = true
                Task { await quick.run(minutes: 15) }
            } label: {
                Label("最近 15 分鐘重點", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.glass)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .transition(.opacity)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: isHeld ? "pause.circle.fill" : "record.circle")
                        .foregroundStyle(isHeld ? Color.orange : Theme.rec)
                        .symbolEffect(.pulse, isActive: recorder.state == .recording)
                    if let started = recorder.startedAt {
                        Text(started, style: .timer).font(.headline.monospacedDigit())
                    }
                }
                Text(session.translatorName).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                Haptics.tap()
                router.showQuickRecap = true
                Task { await quick.run(minutes: 15) }
            } label: {
                Image(systemName: "sparkles").padding(.vertical, 4)
            }
            .buttonStyle(.glass)
            .accessibilityLabel("最近 15 分鐘重點")
            if isHeld {
                Button { Task { await recorder.resume() } } label: { Image(systemName: "play.fill").padding(.vertical, 4) }
                    .buttonStyle(.glass)
                    .accessibilityLabel("繼續")
            } else {
                Button { recorder.pause() } label: { Image(systemName: "pause.fill").padding(.vertical, 4) }
                    .buttonStyle(.glass)
                    .accessibilityLabel("暫停")
            }
            Button(role: .destructive) {
                Task { await recorder.stop() }
            } label: {
                Text("下課").fontWeight(.semibold).padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.rec)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 12)
        // 跟下面的分頁列留一點距離，兩塊玻璃才不會黏在一起
        .padding(.bottom, 12)
    }
}

/// 閱讀模式的一句：翻譯用襯線字，最新一句加大加粗，原文小字放下面。
private struct ReadingLine: View {
    let line: LiveLine
    let showSource: Bool
    let sourceIsMain: Bool
    let current: Bool

    static let currentFont = Font.system(.title2, design: .serif).weight(.bold)
    static let pastFont = Font.system(.title3, design: .serif).weight(.medium)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if sourceIsMain {
                Text(line.source)
                    .font(current ? Self.currentFont : Self.pastFont)
                    .foregroundStyle(current ? .primary : .secondary)
            } else {
                if let t = line.translation {
                    if !t.isEmpty {
                        Text(t)
                            .font(current ? Self.currentFont : Self.pastFont)
                            .foregroundStyle(current ? .primary : .secondary)
                    }
                } else {
                    Text("翻譯中…").font(.footnote).foregroundStyle(.tertiary)
                }
                if showSource {
                    Text(line.source).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
}

/// 字幕模式的一句。emphasis：0 最舊（最淡）、1、2 最新（最大）。
private struct CaptionLine: View {
    let source: String
    let translation: String?
    let showSource: Bool
    let sourceIsMain: Bool
    let emphasis: Int

    private var opacity: Double { [0.35, 0.6, 1][min(max(emphasis, 0), 2)] }
    private var mainFont: Font { emphasis == 2 ? .title.weight(.semibold) : .title3 }
    private var subFont: Font { emphasis == 2 ? .body.weight(.medium) : .subheadline }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if sourceIsMain {
                Text(source).font(mainFont)
            } else {
                // 中文翻譯放大，原文小字放下面
                if let translation, !translation.isEmpty {
                    Text(translation).font(mainFont)
                    if showSource {
                        Text(source).font(subFont).foregroundStyle(.secondary)
                    }
                } else {
                    Text(source).font(subFont).foregroundStyle(.secondary)
                }
            }
        }
        .opacity(opacity)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 課後：重點、術語、錄音、雙語逐字稿。
struct LectureDetailView: View {
    let id: UUID
    @Environment(RecapStore.self) private var store
    @Environment(ProcessingQueue.self) private var queue
    @State private var renaming = false
    @State private var newName = ""
    /// nil：照預設（有校正版就看校正版，沒有就顯示原文）
    @State private var showSource: Bool?
    @State private var showingNotes = false
    @State private var importingFile = false
    @State private var notice: String?
    @State private var player = LecturePlayerModel()
    @State private var askConsent = false

    var body: some View {
        if let lecture = store.lecture(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let notes = lecture.claudeNotes, !notes.isEmpty {
                        // Muse 整理好了：直接看它的筆記，下面不再重複整理
                        MuseNotesCard(label: "Muse 課堂筆記", raw: notes, sheetTitle: lecture.displayTitle)
                    } else {
                        richNotesCard(lecture)
                    }
                    if !lecture.failedParts.isEmpty { failedPartsCard(lecture) }
                    summaryCard(lecture)
                    if !lecture.audioParts.isEmpty {
                        Card {
                            HStack {
                                Text("錄音").font(.headline)
                                Spacer()
                                if lecture.audioParts.count > 1 {
                                    Text("\(lecture.audioParts.count) 個檔案・\(player.total.clockText)").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            LecturePlayerView(model: player)
                            if lecture.audioParts.count > 1 { partList(lecture) }
                        }
                    }
                    if !lecture.hasCorrection, let refined = lecture.refinedTranscript, !refined.isEmpty {
                        Card {
                            DisclosureGroup {
                                Text(refined).font(.subheadline).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            } label: {
                                Label("中英合併逐字稿", systemImage: "text.badge.checkmark").font(.headline)
                            }
                        }
                    }
                    transcriptCard(lecture)
                    AIHubLectureSyncRow(lecture: lecture)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .navigationTitle(lecture.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { player.load(playerItems(lecture)) }
            .onChange(of: lecture.audioParts) { player.load(playerItems(lecture)) }
            .onDisappear { player.stop() }
            .correctionConsent(isPresented: $askConsent) { queue.requestCorrection(lecture: lecture.id) }
            // 螢幕感知：Siri 知道「這堂課」是哪一堂
            .userActivity(SiriScreen.lectureActivity) { activity in
                activity.title = lecture.displayTitle
                activity.appEntityIdentifier = EntityIdentifier(for: LectureEntity.self, identifier: lecture.id)
            }
            .toolbar {
                NavigationLink(value: AskRoute(scope: .lecture(lecture.id))) { Image(systemName: "questionmark.bubble") }
                ShareLink(item: MarkdownExport.lecture(lecture)) { Image(systemName: "square.and.arrow.up") }
                Menu {
                    Button("重新命名", systemImage: "pencil") { newName = lecture.name ?? lecture.displayTitle; renaming = true }
                    Picker(selection: Binding(get: { lecture.subject ?? .general }, set: { value in
                        var updated = lecture
                        updated.subject = value
                        store.upsertLecture(updated)
                        Haptics.selection()
                    })) {
                        ForEach(SchoolSubject.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    } label: {
                        Label("科目：\(lecture.subject?.title ?? "未判斷")", systemImage: "books.vertical")
                    }
                    .pickerStyle(.menu)
                    if AIConfig.usesClaude, !lecture.lines.isEmpty {
                        Button(lecture.correction == nil ? "AI 校正逐字稿" : "重新校正逐字稿", systemImage: "text.badge.checkmark") {
                            startCorrection(lecture)
                        }
                        .disabled(queue.activeCorrection == lecture.id || lecture.correction?.state == .queued)
                    }
                    Button("重新整理重點", systemImage: "sparkles") { queue.resummarizeLecture(lecture.id) }
                    if AIConfig.usesCloud {
                        Button("重新製作詳細筆記", systemImage: "doc.richtext") { queue.regenerateRichNotes(lecture.id) }
                    }
                    Section("用其他 AI 做筆記") {
                        exportMenuItems(lecture)
                    }
                } label: { Image(systemName: "ellipsis") }
            }
            .documentPicker(isPresented: $importingFile, types: Self.importTypes) { url in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let data = (try? Data(contentsOf: url)) ?? Data()
                importNotes(String(decoding: data, as: UTF8.self), into: lecture)
            }
            .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("好") { notice = nil }
            }
            .alert("課堂名稱", isPresented: $renaming) {
                TextField("例如：經濟學原理", text: $newName)
                Button("儲存") {
                    var updated = lecture
                    updated.name = newName
                    store.upsertLecture(updated)
                }
                Button("取消", role: .cancel) {}
            }
        } else {
            ContentUnavailableView("找不到這堂課", systemImage: "questionmark")
        }
    }

    static let importTypes: [UTType] = [.html, .plainText, .text, .utf8PlainText] + [UTType(filenameExtension: "md")].compactMap { $0 }

    private func playerItems(_ lecture: Lecture) -> [LecturePlayerModel.Item] {
        lecture.orderedParts.enumerated().map { index, part in
            LecturePlayerModel.Item(url: store.audioURL(part.file), base: lecture.base(of: part), duration: part.duration,
                                    title: part.name ?? "第 \(index + 1) 段・\(part.start.hm)")
        }
    }

    private func startCorrection(_ lecture: Lecture) {
        CorrectionRequest.start(asking: $askConsent) { queue.requestCorrection(lecture: lecture.id) }
    }

    /// 轉文字失敗的音檔：各自重試，不會重複加句子
    private func failedPartsCard(_ lecture: Lecture) -> some View {
        Card {
            Label("有 \(lecture.failedParts.count) 個音檔沒轉成文字", systemImage: "exclamationmark.triangle")
                .font(.headline).foregroundStyle(.orange)
            ForEach(lecture.failedParts, id: \.file) { part in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(part.name ?? part.start.hm).font(.subheadline).lineLimit(1)
                        Text(part.error ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("重試") {
                        Haptics.tap()
                        queue.retryPart(lecture: lecture.id, file: part.file)
                    }
                    .buttonStyle(.glass)
                }
            }
            Text("這些檔案轉好之前，重點和筆記不算完整。").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func transcriptCard(_ lecture: Lecture) -> some View {
        let raw = showSource ?? !lecture.hasCorrection
        let parts = lecture.orderedParts
        let multi = parts.count > 1
        let review = Set(lecture.lines.filter { $0.review == true }.map(\.id))
        return Card {
            HStack {
                Text("逐字稿（\(lecture.lines.count) 句）").font(.headline)
                Spacer()
                Toggle("原文", isOn: Binding(get: { raw }, set: { showSource = $0 })).fixedSize().font(.footnote)
            }
            if lecture.end != nil {
                CorrectionStatusRow(id: lecture.id, info: lecture.correction, isCurrent: lecture.correctionIsCurrent,
                                    hasText: !lecture.lines.isEmpty, hasCorrected: lecture.hasCorrection) {
                    startCorrection(lecture)
                }
            }
            // 校正版：被當成雜訊清掉的句子不顯示（切到「原文」還看得到）
            let visible = raw ? lecture.lines : lecture.lines.filter { !$0.isCleared }
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, line in
                if multi, let divider = partDivider(lecture, parts: parts, line: line, previous: index > 0 ? visible[index - 1] : nil) {
                    Text(divider)
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.top, index > 0 ? 8 : 0)
                }
                transcriptLine(line, lecture: lecture, raw: raw, flagged: !raw && review.contains(line.id))
            }
        }
    }

    /// 多個音檔：每個檔案的長度、轉文字狀態，點了從那個檔案開頭播
    private func partList(_ lecture: Lecture) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(lecture.orderedParts.enumerated()), id: \.element.file) { index, part in
                Button {
                    player.play(at: lecture.base(of: part))
                } label: {
                    HStack(spacing: 8) {
                        Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 18)
                        Text(part.name ?? part.start.hm).font(.subheadline).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(part.duration.clockText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        partStatus(lecture, part)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("從這個檔案開頭播放")
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func partStatus(_ lecture: Lecture, _ part: AudioPart) -> some View {
        if part.error != nil {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("轉文字失敗")
        } else if lecture.recordOnly == true, part.transcribed != true, lecture.transcribedAfterClass != true {
            Image(systemName: "clock").foregroundStyle(.secondary).accessibilityLabel("等待轉文字")
        } else {
            Image(systemName: "checkmark.circle").foregroundStyle(.secondary).accessibilityLabel("已轉文字")
        }
    }

    /// 換到下一個音檔時的分隔標題
    private func partDivider(_ lecture: Lecture, parts: [AudioPart], line: LiveLine, previous: LiveLine?) -> String? {
        guard let current = lecture.locate(line.offset)?.index else { return nil }
        if let previous, lecture.locate(previous.offset)?.index == current { return nil }
        let part = parts[current]
        return "第 \(current + 1)／\(parts.count) 個檔案" + (part.name.map { "・\($0)" } ?? "")
    }

    private func transcriptLine(_ line: LiveLine, lecture: Lecture, raw: Bool, flagged: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                player.play(at: line.offset)
            } label: {
                Text(line.offset.clockText).font(.caption2.monospacedDigit())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tertiary)
            .disabled(lecture.audioParts.isEmpty)
            .accessibilityLabel("從 \(line.offset.clockText) 播放")
            if lecture.hasCorrection {
                // 有校正版：開關切換原始辨識／校正版，翻譯照常顯示
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if flagged { ReviewMark() }
                    Text(raw ? line.source : line.text)
                        .font(.subheadline)
                        .foregroundStyle(raw ? .secondary : .primary)
                }
                if let t = line.translation, !t.isEmpty { Text(t) }
            } else {
                let translated = !(line.translation ?? "").isEmpty
                if raw || !translated { Text(line.source).font(.subheadline).foregroundStyle(translated ? .secondary : .primary) }
                if let t = line.translation, !t.isEmpty { Text(t) }
            }
        }
        .textSelection(.enabled)
    }

    private func exportText(_ lecture: Lecture) -> String {
        let transcript = lecture.bestTranscript
        return RichNotes.exportText(lecture: lecture, transcript: transcript, memory: LearningMemory.previousLectureContext(for: lecture, in: store))
    }

    private func exportFileURL(_ lecture: Lecture) -> URL {
        let safe = lecture.displayTitle.replacingOccurrences(of: "/", with: "-").prefix(40)
        let url = FileManager.default.temporaryDirectory.appending(path: "\(safe)-逐字稿與提示詞.txt")
        try? exportText(lecture).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @ViewBuilder
    private func exportMenuItems(_ lecture: Lecture) -> some View {
        Button("複製逐字稿＋提示詞", systemImage: "doc.on.doc") { copyExport(lecture) }
            .disabled(lecture.lines.isEmpty)
        ShareLink(item: exportFileURL(lecture)) { Label("分享成文字檔", systemImage: "square.and.arrow.up") }
            .disabled(lecture.lines.isEmpty)
        Button("從剪貼簿匯入筆記", systemImage: "doc.on.clipboard") { importFromClipboard(lecture) }
        Button("從檔案匯入筆記", systemImage: "folder") { importingFile = true }
    }

    private func copyExport(_ lecture: Lecture) {
        UIPasteboard.general.string = exportText(lecture)
        Haptics.success()
        notice = "已複製逐字稿和提示詞。貼給任何 AI，把它產生的 notes.html（或整段回覆）存起來，再回來按「匯入」。"
    }

    private func importFromClipboard(_ lecture: Lecture) {
        importNotes(UIPasteboard.general.string ?? "", into: lecture)
    }

    private func importNotes(_ raw: String, into lecture: Lecture) {
        guard let html = RichNotes.importNotes(raw), html.count > 40 else {
            Haptics.error()
            notice = "看不懂這份內容。請貼上 AI 產生的 HTML 或 Markdown 筆記。"
            return
        }
        guard var latest = store.lecture(lecture.id) else { return }
        latest.richNotes = html
        latest.richNotesError = nil
        store.upsertLecture(latest)
        Haptics.success()
        showingNotes = true
        // 筆記換了：設定有開就同步到 AI Hub
        Task { await AIHubSync.shared.autoSync() }
    }

    @ViewBuilder
    private func richNotesCard(_ lecture: Lecture) -> some View {
        if let html = lecture.richNotes, !html.isEmpty {
            Button {
                Haptics.tap()
                showingNotes = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "doc.richtext").font(.title2).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("詳細課程筆記").font(.headline).foregroundStyle(.primary)
                        Text("流程、重點、會考、補充、事實查核、單字表").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showingNotes) { RichNotesSheet(lecture: lecture, html: html) }
        } else if !AIConfig.usesMuse, !AIConfig.usesCloud || lecture.richNotesError != nil, !lecture.lines.isEmpty {
            Card {
                Label("用任何 AI 做課程筆記", systemImage: "doc.richtext").font(.headline)
                Text("1. 按「匯出」複製逐字稿和提示詞，貼給 ChatGPT、Claude、Gemini 等任何 AI。\n2. 把 AI 產生的 notes.html 檔案或回覆內容匯回來，這裡就會用整理好的排版顯示。")
                    .font(.footnote).foregroundStyle(.secondary)
                if let error = lecture.richNotesError {
                    Label("\(AIConfig.engineName) 失敗：\(error)", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote)
                }
                HStack {
                    Button("匯出", systemImage: "doc.on.doc") { copyExport(lecture) }
                    Menu {
                        Button("從剪貼簿貼上", systemImage: "doc.on.clipboard") { importFromClipboard(lecture) }
                        Button("選擇檔案", systemImage: "folder") { importingFile = true }
                    } label: {
                        Label("匯入", systemImage: "square.and.arrow.down")
                    }
                    if AIConfig.usesCloud {
                        Button("\(AIConfig.engineName) 再試") { queue.regenerateRichNotes(lecture.id) }
                    }
                }
                .buttonStyle(.glass)
            }
        } else if AIConfig.usesCloud, lecture.summary != nil {
            Card {
                if let error = lecture.richNotesError {
                    Label("課程筆記失敗：\(error)", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote)
                    Button("再試一次") { queue.regenerateRichNotes(lecture.id) }.buttonStyle(.glass)
                } else {
                    HStack {
                        ThinkingIndicator(activity: .writingNotes)
                        Text("\(AIConfig.engineName) 正在製作詳細課程筆記…").foregroundStyle(.secondary)
                    }
                    Button("現在製作") { queue.kick(summaries: true) }.buttonStyle(.glass)
                }
            }
        }
    }

    private func summaryCard(_ lecture: Lecture) -> some View {
        Card {
            HStack(spacing: 6) {
                if let subject = lecture.subject, subject != .general {
                    Label(subject.title, systemImage: subject.symbol)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.tint.opacity(0.12), in: Capsule())
                }
                Text("\(lecture.start.formatted(date: .abbreviated, time: .shortened))\(lecture.end.map { "–\($0.hm)" } ?? "")")
            }
            .font(.subheadline).foregroundStyle(.secondary)
            if let s = lecture.summary, !s.title.isEmpty {
                if s.incomplete == true {
                    Label("有音檔沒轉成文字，這份重點不完整", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if lecture.correctionIsCurrent, let corrected = lecture.correction?.correctedAt, s.generatedAt < corrected {
                    // 舊的筆記不自動覆蓋：讓使用者自己決定要不要重做
                    HStack {
                        Label("這份重點是用校正前的逐字稿整理的", systemImage: "info.circle")
                            .font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button("重新整理") { queue.resummarizeLecture(lecture.id) }.font(.footnote)
                    }
                }
                Text(s.title).font(.title2.bold())
                Text(s.overview)
                if !s.keyPoints.isEmpty {
                    Text("課堂重點").font(.headline).padding(.top, 4)
                    BulletList(items: s.keyPoints)
                }
                if let exam = s.examPoints, !exam.isEmpty {
                    Label(lecture.subject?.isSeminar == true ? "講者強調" : "老師說會考", systemImage: "star.fill")
                        .font(.headline).foregroundStyle(.orange).padding(.top, 4)
                    BulletList(items: exam, symbol: "star", tint: .orange)
                }
                if !s.terms.isEmpty {
                    Text("術語").font(.headline).padding(.top, 4)
                    BulletList(items: s.terms, symbol: "character.book.closed", tint: .purple)
                }
                if !s.todos.isEmpty {
                    Text("作業與提醒").font(.headline).padding(.top, 4)
                    TodoList(items: s.todos, source: "Recap 課堂：\(lecture.displayTitle)")
                }
                NavigationLink(value: AskRoute(scope: .lecture(lecture.id))) {
                    Label("對這堂課追問", systemImage: "questionmark.bubble")
                }
                .buttonStyle(.glass)
                .padding(.top, 4)
            } else if let error = lecture.summaryError {
                Label("整理重點失敗：\(error)", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                Button("再試一次") { queue.resummarizeLecture(lecture.id) }.buttonStyle(.glass)
            } else if lecture.end == nil {
                Text("上課中，下課後會整理重點。").foregroundStyle(.secondary)
            } else if lecture.needsTranscription {
                HStack {
                    ThinkingIndicator(activity: .transcribing)
                    Text("下課了，正在把錄音轉成文字…").foregroundStyle(.secondary)
                }
                Button("現在整理") { queue.kick(summaries: true) }.buttonStyle(.glass)
            } else if lecture.lines.isEmpty {
                Text("這堂課沒有辨識到內容。").foregroundStyle(.secondary)
            } else if lecture.claudeNotes != nil {
                // 已經有 Muse 的筆記，不再顯示整理中
                NavigationLink(value: AskRoute(scope: .lecture(lecture.id))) {
                    Label("對這堂課追問", systemImage: "questionmark.bubble")
                }
                .buttonStyle(.glass)
            } else if AIConfig.usesMuse {
                Label("逐字稿已交給 Muse，整理好會自動出現在上面。", systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("立即同步") { Task { await RecapSync.run() } }.buttonStyle(.glass)
            } else {
                HStack {
                    ThinkingIndicator(activity: .summarizing)
                    Text(queue.readiness == .available ? "正在整理重點…" : queue.readiness.message).foregroundStyle(.secondary)
                }
                Button("現在整理") { queue.kick(summaries: true) }.buttonStyle(.glass)
            }
        }
    }
}
