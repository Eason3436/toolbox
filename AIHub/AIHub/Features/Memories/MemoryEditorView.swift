import SwiftUI
import HubKit

/// 新增或修改記憶：標題、正文（Markdown，可預覽）、搜尋標籤、分享範圍。
/// 修改一定帶 expected_revision；409 時讀最新版給使用者選，絕不直接覆蓋。
struct MemoryEditorView: View {
    enum Mode {
        case create
        case edit(MemoryDetail)
    }

    let mode: Mode
    @Environment(MemoryAccessStore.self) private var access
    /// 新增時放進哪個記憶庫；nil＝未分類。
    @State private var libraryID: String?
    /// 伺服器確認成功後呼叫（結果、標題）。
    let onSaved: (HubWriteResult, String) -> Void

    @Environment(MemoryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var content: String
    @State private var tags: String
    @State private var visibility: MemoryVisibility
    /// 新增用的 request_key：整個編輯期間固定，重送時伺服器能認出是同一筆。
    @State private var requestKey = UUID().uuidString
    /// 修改的基準版本（expected_revision）。
    @State private var baseRevision: Int?
    @State private var originalVisibility: MemoryVisibility?
    @State private var original: MemoryFields?
    /// 409／結果不確定時讀回來的最新版本。
    @State private var latest: MemoryDetail?
    @State private var latestError: HubAPIError?
    @State private var showingPreview = false
    @State private var confirmDiscard = false
    @State private var isSaving = false
    @State private var notice: HubNotice?

    init(mode: Mode, libraryID: String? = nil, onSaved: @escaping (HubWriteResult, String) -> Void) {
        self.mode = mode
        _libraryID = State(initialValue: libraryID)
        self.onSaved = onSaved
        switch mode {
        case .create:
            _title = State(initialValue: "")
            _content = State(initialValue: "")
            _tags = State(initialValue: "")
            _visibility = State(initialValue: .personal)
            _original = State(initialValue: MemoryFields(title: "", content: "", searchTags: "", visibility: .personal))
        case .edit(let detail):
            let memory = detail.memory
            let fields = MemoryFields(
                title: memory.title,
                content: memory.content ?? "",
                searchTags: memory.searchTags ?? "",
                visibility: memory.visibility ?? .personal
            )
            _title = State(initialValue: fields.title)
            _content = State(initialValue: fields.content)
            _tags = State(initialValue: fields.searchTags)
            _visibility = State(initialValue: fields.visibility)
            _baseRevision = State(initialValue: memory.revision)
            _originalVisibility = State(initialValue: memory.visibility)
            _original = State(initialValue: fields)
        }
    }

    /// 不能編輯的原因（沒有就是 nil）。正文沒讀到時不開放：送出空正文會把原本的內容蓋掉。
    static func editBlocker(for detail: MemoryDetail) -> String? {
        if let reason = detail.memory.editability.reason { return reason }
        if detail.memory.content == nil {
            return "伺服器這次沒有回傳正文。為了不把原本的內容蓋掉，暫時不能編輯。"
        }
        return nil
    }

    private var isCreate: Bool {
        if case .create = mode { return true }
        return false
    }

    private var fields: MemoryFields {
        MemoryFields(title: title, content: content, searchTags: tags, visibility: visibility)
    }

    private var isDirty: Bool {
        fields != original
    }

    private var allowedVisibilities: [MemoryVisibility] {
        isCreate ? MemoryVisibility.creatable : MemoryVisibility.allowedTargets(from: originalVisibility)
    }

    private var librarySelection: Binding<String> {
        Binding(
            get: { libraryID ?? access.libraries.first { $0.kind == .unclassified }?.id ?? "" },
            set: { libraryID = $0 }
        )
    }

    private var validationIssue: String? {
        switch mode {
        case .create:
            return MemoryCreate(requestKey: requestKey, fields: fields).validationIssue()
        case .edit(let detail):
            guard let baseRevision else { return MemoryEditability.missingRevision.reason }
            return MemoryUpdate(memoryID: detail.memory.id, expectedRevision: baseRevision, fields: fields, originalVisibility: originalVisibility).validationIssue()
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if latest != nil || latestError != nil {
                    conflictSection
                }
                Section("標題") {
                    TextField("記憶標題", text: $title, axis: .vertical)
                        .lineLimit(1...3)
                        .accessibilityIdentifier("memoryTitleField")
                }
                if isCreate, !access.libraries.isEmpty {
                    Section {
                        Picker("記憶庫", selection: librarySelection) {
                            ForEach(access.libraries) { library in
                                Label(library.name, systemImage: library.systemImage).tag(library.id)
                            }
                        }
                        .accessibilityIdentifier("memoryLibraryPicker")
                    } footer: {
                        Text("記憶庫決定哪些 AI 可以存取，之後可以再移動。")
                    }
                }
                Section {
                    Picker("分享範圍", selection: $visibility) {
                        ForEach(allowedVisibilities, id: \.self) { option in
                            Label(option.label, systemImage: option.systemImage).tag(option)
                        }
                    }
                    .accessibilityIdentifier("memoryVisibilityPicker")
                } header: {
                    Text("分享範圍")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(visibility.explanation)
                        if originalVisibility == .shared, visibility != .shared {
                            Text("改成個人或私人之後，App 沒辦法再把它改回共用。")
                                .foregroundStyle(.orange)
                        } else if originalVisibility != .shared {
                            Text("App 不會把記憶擴大成共用。")
                        }
                    }
                }
                Section {
                    TextField("例如：學測, 英文, 計畫", text: $tags, axis: .vertical)
                        .lineLimit(1...3)
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("memoryTagsField")
                } header: {
                    Text("搜尋標籤")
                } footer: {
                    Text("用逗號分開。搜尋時會比對這些字。")
                }
                Section {
                    Picker("正文顯示", selection: $showingPreview) {
                        Text("編輯").tag(false)
                        Text("預覽").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    if showingPreview {
                        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("沒有正文")
                                .foregroundStyle(.secondary)
                        } else {
                            MarkdownView(content)
                        }
                    } else {
                        TextEditor(text: $content)
                            .font(.body.monospaced())
                            .frame(minHeight: 260)
                            .accessibilityLabel("正文")
                            .accessibilityIdentifier("memoryContentEditor")
                    }
                } header: {
                    Text("正文（Markdown）")
                } footer: {
                    Text("\(content.count.formatted()) 字")
                }
                if let issue = validationIssue, isDirty || isCreate {
                    Section {
                        Label(issue, systemImage: "exclamationmark.circle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle(isCreate ? "新增記憶" : "編輯記憶")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if isDirty { confirmDiscard = true } else { dismiss() }
                    }
                    .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                            .accessibilityLabel("正在儲存")
                    } else {
                        Button(isCreate ? "新增" : "儲存") {
                            Task { await save() }
                        }
                        .disabled(validationIssue != nil || (!isCreate && !isDirty) || latest != nil)
                        .accessibilityIdentifier("saveMemoryButton")
                    }
                }
            }
            .confirmationDialog("放棄這次的修改？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("放棄修改", role: .destructive) { dismiss() }
                Button("繼續編輯", role: .cancel) {}
            }
            .interactiveDismissDisabled(isDirty || isSaving)
            .hubNotice($notice)
        }
    }

    // MARK: - 衝突

    @ViewBuilder
    private var conflictSection: some View {
        Section {
            if let latest {
                VStack(alignment: .leading, spacing: 6) {
                    Label("伺服器上已經是第 \(latest.currentRevision.map { "\($0)" } ?? "?") 版", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                    Text("你的修改還沒送出，也沒有覆蓋任何內容。請選擇要怎麼做：")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(changeSummary(latest))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button("改用最新版本（放棄我的修改）") {
                    adopt(latest)
                }
                .accessibilityIdentifier("adoptLatestButton")
                Button("保留我的修改，以最新版為基準") {
                    rebase(on: latest)
                }
                .accessibilityIdentifier("keepMineButton")
            } else if let latestError {
                Label("讀取最新版本失敗：\(latestError.presentation.title)", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                Button("再讀一次最新版本") {
                    Task { await loadLatest() }
                }
            }
        } header: {
            Text("版本衝突")
        }
    }

    private func changeSummary(_ latest: MemoryDetail) -> String {
        let memory = latest.memory
        var parts: [String] = []
        if let original {
            if memory.title != original.title { parts.append("標題") }
            if let content = memory.content, content != original.content { parts.append("正文") }
            if (memory.searchTags ?? "") != original.searchTags { parts.append("標籤") }
            if let visibility = memory.visibility, visibility != original.visibility { parts.append("分享範圍") }
            if memory.archived { parts.append("已封存") }
        }
        return parts.isEmpty ? "最新版本的欄位看起來跟你開始編輯時一樣（可能只有版本號變了）。" : "別處改了：\(parts.joined(separator: "、"))。"
    }

    /// 放棄自己的修改，改用伺服器的最新內容。
    private func adopt(_ latest: MemoryDetail) {
        let memory = latest.memory
        let fields = MemoryFields(
            title: memory.title,
            content: memory.content ?? content,
            searchTags: memory.searchTags ?? "",
            visibility: memory.visibility ?? visibility
        )
        title = fields.title
        content = fields.content
        tags = fields.searchTags
        visibility = fields.visibility
        original = fields
        baseRevision = memory.revision
        originalVisibility = memory.visibility
        self.latest = nil
    }

    /// 保留自己的修改，基準改成最新版（使用者明確按了才改，之後要再按一次儲存）。
    private func rebase(on latest: MemoryDetail) {
        let memory = latest.memory
        baseRevision = memory.revision
        originalVisibility = memory.visibility
        if !allowedVisibilities.contains(visibility) {
            visibility = memory.visibility ?? .personal
        }
        if let content = memory.content {
            original = MemoryFields(title: memory.title, content: content, searchTags: memory.searchTags ?? "", visibility: memory.visibility ?? visibility)
        }
        self.latest = nil
        notice = HubNotice(tone: .warning, title: "已改用第 \(memory.revision.map { "\($0)" } ?? "?") 版為基準", message: "你的修改還在，確認後再按一次「儲存」。")
    }

    private func loadLatest() async {
        guard case .edit(let detail) = mode else { return }
        latestError = nil
        do throws(HubAPIError) {
            latest = try await store.detail(id: detail.memory.id)
        } catch {
            if case .cancelled = error { return }
            latestError = error
        }
    }

    // MARK: - 儲存

    private func save() async {
        guard validationIssue == nil else { return }
        isSaving = true
        defer { isSaving = false }
        switch mode {
        case .create:
            let request = MemoryCreate(requestKey: requestKey, fields: fields, libraryID: libraryID)
            let outcome = await store.create(request)
            switch outcome {
            case .saved(let result):
                onSaved(result, fields.title)
                dismiss()
            case .failed(_, uncertain: true):
                notice = HubNotice(
                    tone: .warning,
                    title: "無法確定有沒有建立",
                    message: "沒有自動重送。先看看列表裡有沒有這筆；再按一次「新增」會沿用同一個 request_key，讓伺服器認得是同一筆。"
                )
            case .abandoned:
                break
            default:
                notice = HubNotice.from(outcome, success: "", successMessage: "", subject: "記憶")
            }
        case .edit(let detail):
            guard let baseRevision else { return }
            let request = MemoryUpdate(memoryID: detail.memory.id, expectedRevision: baseRevision, fields: fields, originalVisibility: originalVisibility)
            let outcome = await store.update(request)
            switch outcome {
            case .saved(let result):
                onSaved(result, fields.title)
                dismiss()
            case .conflict, .failed(_, uncertain: true):
                notice = HubNotice.from(outcome, success: "", successMessage: "", subject: "記憶")
                await loadLatest()
                if let latest, latest.memory.revision != baseRevision, Self.matches(latest.memory, fields) {
                    // 結果不確定，但伺服器上的最新版本就是這次送出的內容：已經存好了。
                    onSaved(HubWriteResult(id: latest.memory.id, revision: latest.memory.revision), fields.title)
                    dismiss()
                }
            case .abandoned:
                break
            case .failed:
                notice = HubNotice.from(outcome, success: "", successMessage: "", subject: "記憶")
            }
        }
    }

    static func matches(_ memory: MemoryRecord, _ fields: MemoryFields) -> Bool {
        memory.title == fields.title
            && memory.content == fields.content
            && (memory.searchTags ?? "") == fields.searchTags
            && memory.visibility == fields.visibility
    }
}
