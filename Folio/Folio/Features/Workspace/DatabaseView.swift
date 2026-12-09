import SwiftData
import SwiftUI

/// 資料庫（資料來源）的列：清單檢視，顯示狀態、日期、選項等常用屬性。可以新增項目、直接勾核取方塊
struct DatabaseView: View {
    let dataSourceID: String

    @Environment(SyncEngine.self) private var sync
    @Environment(Outbox.self) private var outbox
    @Environment(\.openRoute) private var openRoute
    @Query private var source: [PageRecord]
    @Query private var rows: [PageRecord]
    @State private var error: String?
    @State private var loading = false
    @State private var sort: RowSort = .edited
    @State private var addingItem = false

    enum RowSort: String, CaseIterable, Identifiable {
        case edited, due, title
        var id: String { rawValue }
        var label: String {
            switch self {
            case .edited: "最後編輯"
            case .due: "日期"
            case .title: "名稱"
            }
        }
    }

    init(dataSourceID: String) {
        self.dataSourceID = dataSourceID
        let id = dataSourceID
        let parent: String? = dataSourceID
        _source = Query(filter: #Predicate<PageRecord> { $0.notionID == id })
        _rows = Query(filter: #Predicate<PageRecord> { $0.parentID == parent }, sort: \PageRecord.lastEditedTime, order: .reverse)
    }

    private var sortedRows: [PageRecord] {
        switch sort {
        case .edited: return rows
        case .title: return rows.sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
        case .due:
            return rows.sorted { (Self.firstDate($0) ?? .distantFuture) < (Self.firstDate($1) ?? .distantFuture) }
        }
    }

    static func firstDate(_ page: PageRecord) -> Date? {
        for value in PropertyValue.parse(page.properties) {
            if case .date(let start, _, _) = value.kind { return start }
        }
        return nil
    }

    var body: some View {
        List {
            if let error {
                Text(error).font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(sortedRows) { row in
                NavigationLink(value: Route.page(row.notionID)) {
                    DatabaseRowView(page: row)
                }
                .contextMenu { PageContextMenu(page: row) }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(source.first?.displayTitle ?? "資料庫")
        .sheet(isPresented: $addingItem) {
            if let source = source.first {
                NewItemSheet(source: source) { id in openRoute(.page(id)) }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { addingItem = true } label: {
                    Image(systemName: "plus")
                }
                .disabled(source.first == nil || !(sync.isConnected || (source.first?.isSample ?? false)))
                .accessibilityLabel("新增項目")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("排序", selection: $sort) {
                        ForEach(RowSort.allCases) { Text($0.label).tag($0) }
                    }
                } label: {
                    Label("排序", systemImage: "arrow.up.arrow.down")
                }
            }
        }
        .overlay {
            if rows.isEmpty {
                if loading { ProgressView() } else {
                    ContentUnavailableView("沒有項目", systemImage: "tablecells")
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        guard sync.isConnected, !(source.first?.isSample ?? false) else { return }
        loading = true
        defer { loading = false }
        do {
            try await sync.loadDataSource(dataSourceID)
            error = nil
        } catch {
            self.error = (error as? NotionError)?.localizedDescription ?? error.localizedDescription
        }
    }
}

struct DatabaseRowView: View {
    let page: PageRecord

    @Environment(\.modelContext) private var context
    @Environment(Outbox.self) private var outbox
    @Environment(SyncEngine.self) private var sync

    var body: some View {
        let values = PropertyValue.parse(page.properties)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let checkbox = values.first(where: { if case .checkbox = $0.kind { return true }; return false }),
                   case .checkbox(let checked) = checkbox.kind {
                    Button {
                        PageWriter.toggleCheckbox(page, property: checkbox.name, context: context, outbox: outbox, sync: sync)
                    } label: {
                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                            .foregroundStyle(checked ? Color.accentColor : .secondary)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(checked ? "標成未完成" : "標成完成")
                    .appFeedback(.selection, trigger: checked)
                }
                Text(page.displayTitle).font(.body).lineLimit(2)
            }
            if !values.isEmpty {
                PropertyChips(values: values.filter { if case .checkbox = $0.kind { return false }; return true })
            }
        }
        .padding(.vertical, 4)
    }
}

/// 屬性小標籤：狀態、日期、選項
struct PropertyChips: View {
    let values: [PropertyValue]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(values.prefix(4)) { value in
                chip(value)
            }
        }
        .font(.caption)
    }

    @ViewBuilder
    private func chip(_ value: PropertyValue) -> some View {
        switch value.kind {
        case .date(let start, let end, let hasTime):
            Label(Self.dateText(start, end: end, hasTime: hasTime), systemImage: "calendar")
                .foregroundStyle(start < Calendar.current.startOfDay(for: .now) ? Color.red : Color.secondary)
        case .status(let name, let color), .select(let name, let color):
            tag(name, color: color)
        case .multiSelect(let names, let colors):
            ForEach(Array(zip(names.prefix(2), colors)), id: \.0) { tag($0.0, color: $0.1) }
        case .text(let text):
            Text(text).foregroundStyle(.secondary).lineLimit(1)
        case .checkbox:
            EmptyView()
        }
    }

    private func tag(_ name: String, color: String) -> some View {
        Text(name)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(NotionColor.tint(color).opacity(color == "default" ? 0.1 : 0.16), in: .capsule)
            .foregroundStyle(color == "default" ? Color.secondary : NotionColor.tint(color))
    }

    static func dateText(_ start: Date, end: Date?, hasTime: Bool) -> String {
        let style: Date.FormatStyle = hasTime ? .dateTime.month().day().hour().minute() : .dateTime.month().day()
        if let end { return start.formatted(style) + " – " + end.formatted(style) }
        return start.formatted(style)
    }
}

/// child_database 區塊：先找出資料來源再顯示
struct DatabaseResolverView: View {
    let databaseID: String
    @Environment(SyncEngine.self) private var sync
    @State private var dataSourceID: String?
    @State private var failed = false

    var body: some View {
        Group {
            if let dataSourceID {
                DatabaseView(dataSourceID: dataSourceID)
            } else if failed {
                ContentUnavailableView("無法打開這個資料庫", systemImage: "tablecells",
                                       description: Text("請確認資料庫已分享給整合。"))
            } else {
                ProgressView()
            }
        }
        .task {
            if let id = await sync.dataSourceID(forDatabase: databaseID) {
                dataSourceID = id
            } else {
                // 示範資料的子資料庫直接就是資料來源
                if sync.isConnected { failed = true } else { dataSourceID = databaseID }
            }
        }
    }
}
