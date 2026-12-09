import SwiftData
import SwiftUI

/// 資料庫的寫入：改屬性、新增項目、新增筆記。先改本機，再排進 Outbox
@MainActor
enum PageWriter {
    /// 資料來源的欄位。資料來源還沒同步到欄位定義時，用這一列自己的屬性推出來（選項只有目前的值）
    static func schema(for page: PageRecord, context: ModelContext) -> [SchemaProperty] {
        if let source = dataSource(of: page, context: context) {
            let parsed = SchemaProperty.parse(source.properties)
            if !parsed.isEmpty { return parsed }
        }
        return page.properties.compactMap { name, value -> SchemaProperty? in
            guard let type = value["type"]?.string else { return nil }
            var options: [SchemaProperty.Option] = []
            if let name = value[type]?["name"]?.string { options.append(.init(name: name, color: value[type]?["color"]?.string ?? "default")) }
            for option in value[type]?.array ?? [] {
                if let name = option["name"]?.string { options.append(.init(name: name, color: option["color"]?.string ?? "default")) }
            }
            return SchemaProperty(id: value["id"]?.string ?? name, name: name, type: type, options: options)
        }
        .sorted { lhs, rhs in lhs.type == "title" && rhs.type != "title" }
    }

    static func dataSource(of page: PageRecord, context: ModelContext) -> PageRecord? {
        guard let id = page.parentID else { return nil }
        var descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.notionID == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    enum WriteError: LocalizedError {
        case invalidNumber(String)
        var errorDescription: String? {
            switch self {
            case .invalidNumber(let name): "「\(name)」要填數字。"
            }
        }
    }

    /// 屬性有改的才送；本機先套用
    static func saveProperties(_ page: PageRecord, schema: [SchemaProperty], drafts: [String: PropertyDraft],
                               context: ModelContext, outbox: Outbox, sync: SyncEngine) throws {
        var properties = page.properties
        var write: [String: JSONValue] = [:]
        for property in schema where property.isEditable {
            guard let draft = drafts[property.name] else { continue }
            let original = properties[property.name]
            guard draft != PropertyCodec.draft(type: property.type, value: original) else { continue }
            guard let value = PropertyCodec.write(type: property.type, draft: draft, original: original),
                  let read = PropertyCodec.read(property, draft: draft, original: original) else {
                throw WriteError.invalidNumber(property.name)
            }
            write[property.name] = value
            properties[property.name] = read
        }
        guard !write.isEmpty else { return }
        let old = page.propertiesJSON
        page.propertiesJSON = JSONValue.object(properties).encoded()
        page.title = NotionItem.pageTitle(.object(properties))
        if !page.isSample {
            outbox.enqueueProperties(pageID: page.notionID, write: write, oldProperties: old,
                                     summary: "更新屬性：\(page.displayTitle)")
        }
        try? context.save()
        Task { await sync.reindex([page]) }
    }

    /// 資料庫列的核取方塊：點一下就改
    static func toggleCheckbox(_ page: PageRecord, property name: String, context: ModelContext, outbox: Outbox, sync: SyncEngine) {
        let current = page.properties[name]?["checkbox"]?.bool ?? false
        let property = SchemaProperty(id: page.properties[name]?["id"]?.string ?? name, name: name, type: "checkbox", options: [])
        try? saveProperties(page, schema: [property], drafts: [name: .checkbox(!current)], context: context, outbox: outbox, sync: sync)
    }

    /// 在資料來源新增一列，回傳本機的暫時 ID
    @discardableResult
    static func createItem(in source: PageRecord, schema: [SchemaProperty], drafts: [String: PropertyDraft],
                           children: [JSONValue] = [],
                           context: ModelContext, outbox: Outbox, sync: SyncEngine) throws -> String {
        var write: [String: JSONValue] = [:]
        var read: [String: JSONValue] = [:]
        for property in schema where property.isEditable {
            guard let draft = drafts[property.name], draft != PropertyCodec.draft(type: property.type, value: nil) || property.type == "title" else { continue }
            guard let value = PropertyCodec.write(type: property.type, draft: draft, original: nil),
                  let local = PropertyCodec.read(property, draft: draft, original: nil) else {
                throw WriteError.invalidNumber(property.name)
            }
            write[property.name] = value
            read[property.name] = local
        }
        let localID = NotionID.makeLocal()
        let title = NotionItem.pageTitle(.object(read))
        let record = PageRecord(notionID: localID, kind: .page, title: title, parentID: source.notionID,
                                parentKind: .dataSource, lastEditedTime: .now)
        record.propertiesJSON = JSONValue.object(read).encoded()
        record.createdTime = .now
        record.databaseID = source.databaseID
        record.isSample = source.isSample
        markEmptyContent(record)
        context.insert(record)
        if !source.isSample {
            var body: [String: JSONValue] = [
                "parent": .object(["type": .string("data_source_id"), "data_source_id": .string(source.notionID)]),
                "properties": .object(write),
            ]
            if !children.isEmpty { body["children"] = .array(children) }
            outbox.enqueueCreatePage(localID: localID, body: .object(body), parentID: source.notionID,
                                     summary: "新增項目：\(title.isEmpty ? "未命名" : title)")
        }
        try? context.save()
        Task { await sync.reindex([record]) }
        return localID
    }

    /// 在某一頁底下新增筆記，回傳本機的暫時 ID（打開後直接編輯）
    @discardableResult
    static func createNote(under parent: PageRecord, title: String = "", context: ModelContext, outbox: Outbox) -> String {
        let localID = NotionID.makeLocal()
        let record = PageRecord(notionID: localID, kind: .page, title: title, parentID: parent.notionID, parentKind: .page, lastEditedTime: .now)
        record.propertiesJSON = JSONValue.object(["title": PropertyCodec.titleRead(title)]).encoded()
        record.createdTime = .now
        record.isSample = parent.isSample
        record.lastViewedAt = .now
        markEmptyContent(record)
        context.insert(record)
        if !parent.isSample {
            let body = JSONValue.object([
                "parent": .object(["type": .string("page_id"), "page_id": .string(parent.notionID)]),
                "properties": .object(["title": PropertyCodec.titleWrite(title)]),
            ])
            outbox.enqueueCreatePage(localID: localID, body: body, parentID: parent.notionID, summary: "新增筆記")
        }
        try? context.save()
        return localID
    }

    /// 在頁面最後加上待辦方塊（期限用 Notion 的日期提及，在 Notion 裡也是真的日期）
    static func appendTodos(_ items: [(title: String, due: Date?)], to page: PageRecord,
                            context: ModelContext, outbox: Outbox, sync: SyncEngine) {
        let pageID = page.notionID
        let blocks = (try? context.fetch(FetchDescriptor<BlockRecord>(predicate: #Predicate { $0.pageID == pageID }))) ?? []
        let last = blocks.filter { $0.parentBlockID == nil }.max { $0.order < $1.order }
        var anchor = last?.blockID
        var order = (last?.order ?? -1) + 1
        for item in items {
            let rich = todoText(item.title, due: item.due)
            let localID = NotionID.makeLocal()
            let raw = BlockWrite.newLocalRaw(id: localID, type: "to_do", rich: rich)
            let record = BlockRecord(blockID: localID, pageID: pageID, parentBlockID: nil, order: order, depth: 0,
                                     type: "to_do", hasChildren: false, raw: raw.encoded(), lastEditedTime: .now)
            context.insert(record)
            if !page.isSample { outbox.enqueueAppend(record: record, raw: raw, parentID: pageID, anchorID: anchor) }
            anchor = localID
            order += 1
        }
        try? context.save()
        sync.contentDidChange(pageID, delay: .zero)
    }

    /// 待辦文字＋日期提及
    static func todoText(_ title: String, due: Date?) -> RichText {
        var spans = [RichSpan(text: title)]
        if let due {
            let start = PropertyCodec.dateString(due, hasTime: false)
            spans.append(RichSpan(text: " "))
            var mention = RichSpan(text: due.formatted(.dateTime.month().day()))
            mention.kind = .mention
            mention.raw = .object([
                "type": .string("mention"),
                "mention": .object(["type": .string("date"), "date": .object(["start": .string(start)])]),
            ])
            spans.append(mention)
        }
        return RichText(spans: spans)
    }

    /// 頁面提及（待辦資料庫的項目裡寫「來源」）
    static func sourceParagraph(_ page: PageRecord) -> JSONValue? {
        guard !page.isSample, !NotionID.isLocal(page.notionID) else { return nil }
        var mention = RichSpan(text: page.displayTitle)
        mention.kind = .mention
        mention.raw = .object(["type": .string("mention"), "mention": .object(["type": .string("page"), "page": .object(["id": .string(page.notionID)])])])
        let rich = RichText(spans: [RichSpan(text: "來源："), mention])
        return BlockWrite.newBlock(type: "paragraph", rich: rich)
    }

    private static func markEmptyContent(_ record: PageRecord) {
        record.plainText = ""
        record.contentHash = PlainText.hash("")
        record.contentFetchedAt = .now
        record.contentEditedTime = record.lastEditedTime
    }
}

/// 編輯資料庫列的屬性：標題、文字、數字、核取方塊、日期、狀態、選項、多選。公式、關聯這類只顯示不能改
struct PropertyEditorSheet: View {
    let page: PageRecord

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(Outbox.self) private var outbox
    @Environment(SyncEngine.self) private var sync
    @State private var schema: [SchemaProperty] = []
    @State private var drafts: [String: PropertyDraft] = [:]
    @State private var error: String?

    var body: some View {
        NavigationStack {
            PropertyForm(schema: schema, drafts: $drafts, error: error)
                .navigationTitle(page.displayTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("儲存") { save() }
                            .fontWeight(.semibold)
                    }
                }
        }
        .onAppear {
            schema = PageWriter.schema(for: page, context: context)
            for property in schema where property.isEditable {
                drafts[property.name] = PropertyCodec.draft(type: property.type, value: page.properties[property.name])
            }
        }
    }

    private func save() {
        do {
            try PageWriter.saveProperties(page, schema: schema, drafts: drafts, context: context, outbox: outbox, sync: sync)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// 在資料庫新增一列
struct NewItemSheet: View {
    let source: PageRecord
    var onCreated: (String) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(Outbox.self) private var outbox
    @Environment(SyncEngine.self) private var sync
    @State private var schema: [SchemaProperty] = []
    @State private var drafts: [String: PropertyDraft] = [:]
    @State private var error: String?

    private var titleName: String? { schema.first { $0.type == "title" }?.name }
    private var hasTitle: Bool {
        guard let titleName, case .text(let text)? = drafts[titleName] else { return false }
        return !text.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            PropertyForm(schema: schema, drafts: $drafts, error: error, focusTitle: true)
                .navigationTitle("新增到「\(source.displayTitle)」")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("新增") { create() }
                            .fontWeight(.semibold)
                            .disabled(!hasTitle)
                    }
                }
        }
        .onAppear {
            schema = SchemaProperty.parse(source.properties)
            if schema.isEmpty { schema = [SchemaProperty(id: "title", name: "Name", type: "title", options: [])] }
            for property in schema where property.isEditable {
                drafts[property.name] = PropertyCodec.draft(type: property.type, value: nil)
            }
        }
    }

    private func create() {
        do {
            let id = try PageWriter.createItem(in: source, schema: schema, drafts: drafts, context: context, outbox: outbox, sync: sync)
            dismiss()
            onCreated(id)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// 屬性表單（編輯、新增共用）
private struct PropertyForm: View {
    let schema: [SchemaProperty]
    @Binding var drafts: [String: PropertyDraft]
    var error: String?
    var focusTitle = false
    @FocusState private var titleFocused: Bool

    var body: some View {
        Form {
            if let error {
                Section { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red) }
            }
            Section {
                ForEach(schema.filter(\.isEditable)) { property in
                    field(property)
                }
            }
            let readOnly = schema.filter { !$0.isEditable }
            if !readOnly.isEmpty {
                Section {
                    ForEach(readOnly) { property in
                        LabeledContent(property.name, value: "在 Notion 編輯")
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("公式、關聯、人員、檔案這類欄位目前只能在 Notion 修改，App 不會動到它們。")
                }
            }
        }
        .onAppear { if focusTitle { titleFocused = true } }
    }

    @ViewBuilder
    private func field(_ property: SchemaProperty) -> some View {
        let binding = Binding<PropertyDraft>(
            get: { drafts[property.name] ?? PropertyCodec.draft(type: property.type, value: nil) },
            set: { drafts[property.name] = $0 }
        )
        switch property.type {
        case "title":
            TextField(property.name, text: textBinding(binding), axis: .vertical)
                .font(.headline)
                .focused($titleFocused)
        case "rich_text":
            LabeledContent(property.name) {
                TextField("空白", text: textBinding(binding), axis: .vertical)
                    .multilineTextAlignment(.trailing)
            }
        case "number":
            LabeledContent(property.name) {
                TextField("空白", text: numberBinding(binding))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
            }
        case "checkbox":
            Toggle(property.name, isOn: checkboxBinding(binding))
        case "date":
            DateField(name: property.name, draft: binding)
        case "select", "status":
            Picker(property.name, selection: choiceBinding(binding)) {
                Text("無").tag(String?.none)
                ForEach(property.options, id: \.name) { option in
                    OptionLabel(option: option).tag(Optional(option.name))
                }
            }
        case "multi_select":
            NavigationLink {
                MultiSelectList(property: property, draft: binding)
            } label: {
                LabeledContent(property.name) {
                    if case .multi(let names) = binding.wrappedValue, !names.isEmpty {
                        Text(names.joined(separator: "、")).lineLimit(1)
                    } else {
                        Text("無")
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    private func textBinding(_ draft: Binding<PropertyDraft>) -> Binding<String> {
        Binding(get: { if case .text(let text) = draft.wrappedValue { return text }; return "" },
                set: { draft.wrappedValue = .text($0) })
    }

    private func numberBinding(_ draft: Binding<PropertyDraft>) -> Binding<String> {
        Binding(get: { if case .number(let text) = draft.wrappedValue { return text }; return "" },
                set: { draft.wrappedValue = .number($0) })
    }

    private func checkboxBinding(_ draft: Binding<PropertyDraft>) -> Binding<Bool> {
        Binding(get: { if case .checkbox(let on) = draft.wrappedValue { return on }; return false },
                set: { draft.wrappedValue = .checkbox($0) })
    }

    private func choiceBinding(_ draft: Binding<PropertyDraft>) -> Binding<String?> {
        Binding(get: { if case .choice(let name) = draft.wrappedValue { return name }; return nil },
                set: { draft.wrappedValue = .choice($0) })
    }
}

private struct OptionLabel: View {
    let option: SchemaProperty.Option
    var body: some View {
        Label {
            Text(option.name)
        } icon: {
            Circle().fill(NotionColor.tint(option.color).opacity(option.color == "default" ? 0.4 : 1)).frame(width: 10, height: 10)
        }
    }
}

private struct DateField: View {
    let name: String
    @Binding var draft: PropertyDraft

    private var date: Date? { if case .date(let date, _) = draft { return date }; return nil }
    private var hasTime: Bool { if case .date(_, let hasTime) = draft { return hasTime }; return false }

    var body: some View {
        Toggle(name, isOn: Binding(
            get: { date != nil },
            set: { on in draft = .date(on ? (date ?? Calendar.current.startOfDay(for: .now)) : nil, hasTime: hasTime) }
        ))
        if let date {
            DatePicker("日期", selection: Binding(get: { date }, set: { draft = .date($0, hasTime: hasTime) }),
                       displayedComponents: hasTime ? [.date, .hourAndMinute] : [.date])
            Toggle("包含時間", isOn: Binding(get: { hasTime }, set: { draft = .date(date, hasTime: $0) }))
        }
    }
}

private struct MultiSelectList: View {
    let property: SchemaProperty
    @Binding var draft: PropertyDraft

    private var selected: [String] { if case .multi(let names) = draft { return names }; return [] }

    var body: some View {
        List(property.options, id: \.name) { option in
            Button {
                var names = selected
                if let index = names.firstIndex(of: option.name) { names.remove(at: index) } else { names.append(option.name) }
                draft = .multi(names)
            } label: {
                HStack {
                    OptionLabel(option: option).foregroundStyle(.primary)
                    Spacer()
                    if selected.contains(option.name) {
                        Image(systemName: "checkmark").foregroundStyle(.tint)
                    }
                }
            }
        }
        .navigationTitle(property.name)
        .overlay {
            if property.options.isEmpty {
                ContentUnavailableView("沒有選項", systemImage: "tag", description: Text("到 Notion 新增選項後再同步一次。"))
            }
        }
    }
}
