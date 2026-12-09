import SwiftData
import SwiftUI

/// 擷取待辦的確認畫面：模型找到的只是候選，每一項都附原文，使用者勾選、改字、改日期後才寫回 Notion。
/// 寫到哪裡：這頁最後（待辦方塊），或設定好的待辦資料庫。已經在那裡的會標成重複、預設不加。
struct TaskReviewSheet: View {
    let page: PageRecord

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(Outbox.self) private var outbox
    @Environment(SyncEngine.self) private var sync
    @AppStorage(SettingsKeys.todoDataSource) private var defaultSource = ""
    @AppStorage(SettingsKeys.todoDateProperty) private var defaultDateProperty = ""
    @Query(filter: #Predicate<PageRecord> { $0.kindRaw == "dataSource" }, sort: \PageRecord.title)
    private var dataSources: [PageRecord]

    enum Phase: Equatable {
        case working
        case ready
        case failed(String)
    }

    @State private var phase: Phase = .working
    @State private var candidates: [TaskCandidate] = []
    /// 空字串＝這頁最後；其他＝資料來源 ID
    @State private var destination = ""
    @State private var added = 0

    private var destinationSource: PageRecord? {
        dataSources.first { $0.notionID == destination }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .working:
                    VStack(spacing: 14) {
                        SummaryGlyph(animating: true)
                            .scaleEffect(1.4)
                        Text("正在從筆記找待辦事項")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let message):
                    ContentUnavailableView("沒辦法擷取", systemImage: "exclamationmark.circle", description: Text(message))
                case .ready:
                    if candidates.isEmpty {
                        ContentUnavailableView("沒有找到待辦", systemImage: "checklist",
                                               description: Text("這篇筆記裡沒有明確要做的事。"))
                    } else {
                        list
                    }
                }
            }
            .navigationTitle("擷取待辦")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(selectedCount > 0 ? "加入 \(selectedCount) 項" : "加入") { add() }
                        .fontWeight(.semibold)
                        .disabled(selectedCount == 0)
                }
            }
        }
        .appFeedback(.success, trigger: added)
        .task { await extract() }
        .onAppear {
            if dataSources.contains(where: { $0.notionID == defaultSource }) { destination = defaultSource }
        }
    }

    // MARK: - 清單

    private var list: some View {
        List {
            Section {
                Picker("加到", selection: $destination) {
                    Text("這頁最後（待辦方塊）").tag("")
                    ForEach(dataSources.filter { $0.isSample == page.isSample }) { source in
                        Text(source.displayTitle).tag(source.notionID)
                    }
                }
            } footer: {
                if destinationSource != nil {
                    Text("會在資料庫新增項目，期限寫進日期欄位，內容附上這篇筆記的連結。")
                }
            }

            Section {
                ForEach($candidates) { $candidate in
                    CandidateRow(candidate: $candidate, duplicate: isDuplicate(candidate))
                }
            } header: {
                Text("找到 \(candidates.count) 項")
            } footer: {
                Text("由 Apple Intelligence 在這台 iPhone 上整理，每一項都對照過筆記原文。日期依筆記建立的時間推算，標「推測」的請確認。")
            }
        }
        .onChange(of: destination) { _, _ in refreshDuplicates() }
    }

    private var selectedCount: Int { candidates.filter { $0.include && !isDuplicate($0) }.count }

    // MARK: - 擷取

    private func extract() async {
        guard IntelligenceService.availability.isAvailable else {
            phase = .failed(IntelligenceService.availability.message)
            return
        }
        guard !page.isExcluded else {
            phase = .failed("這頁已排除在 AI 之外。")
            return
        }
        let text = page.plainText ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            phase = .failed("這頁沒有文字。")
            return
        }
        let pageID = page.notionID
        let records = (try? context.fetch(FetchDescriptor<BlockRecord>(predicate: #Predicate { $0.pageID == pageID }))) ?? []
        let blocks: [(id: String, type: String, text: String)] = records.compactMap { record in
            guard BlockWrite.isEditable(record.type), let raw = JSONValue.decode(record.raw) else { return nil }
            return (id: record.blockID, type: record.type, text: BlockWrite.richText(raw).plain)
        }
        let source = TaskExtractor.Source(title: page.displayTitle, text: text, blocks: blocks,
                                          reference: page.createdTime ?? page.lastEditedTime)
        do {
            candidates = try await TaskExtractor.extract(source)
            refreshDuplicates()
            withAnimation(Motion.fade) { phase = .ready }
        } catch is CancellationError {
        } catch {
            phase = .failed(IntelligenceService.describe(error))
        }
    }

    // MARK: - 去重複

    @State private var existingTitles: [String] = []

    private func refreshDuplicates() {
        if let source = destinationSource {
            let parent: String? = source.notionID
            let rows = (try? context.fetch(FetchDescriptor<PageRecord>(predicate: #Predicate { $0.parentID == parent }))) ?? []
            existingTitles = rows.map(\.title)
        } else {
            let pageID = page.notionID
            let records = (try? context.fetch(FetchDescriptor<BlockRecord>(predicate: #Predicate { $0.pageID == pageID && $0.type == "to_do" }))) ?? []
            existingTitles = records.compactMap { JSONValue.decode($0.raw).map { BlockWrite.richText($0).plain } }
        }
        for index in candidates.indices where isDuplicate(candidates[index]) {
            candidates[index].include = false
        }
    }

    private func isDuplicate(_ candidate: TaskCandidate) -> Bool {
        if destinationSource == nil, candidate.isTodoBlock { return true }
        return existingTitles.contains { TaskExtractor.isDuplicate($0, candidate.title) || TaskExtractor.isDuplicate($0, candidate.evidence) }
    }

    // MARK: - 寫入

    private func add() {
        let chosen = candidates.filter { $0.include && !isDuplicate($0) }
        guard !chosen.isEmpty else { return }
        if let source = destinationSource {
            let schema = SchemaProperty.parse(source.properties)
            let titleName = schema.first { $0.type == "title" }?.name ?? "Name"
            let dateName = schema.first { $0.type == "date" && $0.name == defaultDateProperty }?.name
                ?? schema.first { $0.type == "date" }?.name
            let children = PageWriter.sourceParagraph(page).map { [$0] } ?? []
            for candidate in chosen {
                var drafts: [String: PropertyDraft] = [titleName: .text(candidate.title)]
                if let dateName, let due = candidate.due { drafts[dateName] = .date(due, hasTime: false) }
                let usable = schema.isEmpty ? [SchemaProperty(id: "title", name: titleName, type: "title", options: [])] : schema
                _ = try? PageWriter.createItem(in: source, schema: usable, drafts: drafts, children: children,
                                               context: context, outbox: outbox, sync: sync)
            }
            defaultSource = source.notionID
        } else {
            PageWriter.appendTodos(chosen.map { (title: $0.title, due: $0.due) }, to: page, context: context, outbox: outbox, sync: sync)
        }
        added += 1
        dismiss()
    }
}

private struct CandidateRow: View {
    @Binding var candidate: TaskCandidate
    let duplicate: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                candidate.include.toggle()
            } label: {
                Image(systemName: candidate.include && !duplicate ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(candidate.include && !duplicate ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(duplicate)
            .accessibilityLabel(candidate.include ? "不要加入" : "加入")

            VStack(alignment: .leading, spacing: 6) {
                TextField("待辦", text: $candidate.title, axis: .vertical)
                    .font(.body)
                    .disabled(duplicate)
                Text("「\(candidate.evidence)」")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                HStack(spacing: 8) {
                    if duplicate {
                        Label("已經在清單裡", systemImage: "checkmark.seal")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let due = candidate.due {
                        DatePicker("期限", selection: Binding(get: { due }, set: { candidate.due = $0; candidate.dueIsGuess = false }),
                                   displayedComponents: .date)
                            .labelsHidden()
                            .font(.caption)
                        if candidate.dueIsGuess {
                            Text("推測")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.15), in: .capsule)
                                .foregroundStyle(.orange)
                        }
                        Button {
                            candidate.due = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("不設期限")
                    } else {
                        Button {
                            candidate.due = Calendar.current.startOfDay(for: .now.addingTimeInterval(86_400))
                        } label: {
                            Label("加期限", systemImage: "calendar.badge.plus").font(.caption)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .opacity(duplicate ? 0.6 : 1)
    }
}
