import SwiftData
import SwiftUI

/// 首頁「今日待辦」：資料庫裡到期（含逾期）還沒完成的項目，加上最近一週筆記裡還沒勾的待辦方塊。
/// 都是從本機快取算出來的，離線也看得到；勾選一樣走 Outbox。
struct TodayTask: Identifiable, Equatable {
    enum Source: Equatable {
        /// 資料庫的一列；`checkbox` 是能直接勾的欄位，`status` 是狀態欄位與「完成」選項
        case row(checkbox: String?, status: (name: String, done: String)?)
        /// 筆記裡的待辦方塊
        case block(blockID: String)

        static func == (lhs: Source, rhs: Source) -> Bool {
            switch (lhs, rhs) {
            case let (.row(a, s1), .row(b, s2)): a == b && s1?.name == s2?.name && s1?.done == s2?.done
            case let (.block(a), .block(b)): a == b
            default: false
            }
        }
    }

    var id: String
    var pageID: String
    var title: String
    /// 頁面標題（待辦方塊才有：「來自 xxx」）
    var context: String?
    var due: Date?
    var source: Source

    var canComplete: Bool {
        switch source {
        case .row(let checkbox, let status): checkbox != nil || status != nil
        case .block: true
        }
    }
}

@MainActor
enum TodayTasks {
    /// 狀態欄位裡代表「做完了」的選項名稱
    static let doneNames: Set<String> = ["完成", "已完成", "做完", "結束", "done", "complete", "completed", "finished", "closed"]

    static func isDoneName(_ name: String) -> Bool {
        doneNames.contains(name.trimmingCharacters(in: .whitespaces).lowercased())
    }

    static func load(context: ModelContext, now: Date = .now, calendar: Calendar = .current) -> [TodayTask] {
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let preferredSource = UserDefaults.standard.string(forKey: SettingsKeys.todoDataSource)
        let preferredDate = UserDefaults.standard.string(forKey: SettingsKeys.todoDateProperty)

        var tasks: [TodayTask] = []

        // 資料庫的列
        let rows = (try? context.fetch(FetchDescriptor<PageRecord>(predicate: #Predicate {
            $0.kindRaw == "page" && ($0.parentKindRaw == "dataSource" || $0.parentKindRaw == "database")
        }))) ?? []
        for row in rows where !row.isExcluded {
            let properties = row.properties
            guard !properties.isEmpty else { continue }
            var dateName: String? = properties.keys.sorted().first(where: { properties[$0]?["type"]?.string == "date" })
            if row.parentID == preferredSource, let preferredDate, properties[preferredDate] != nil { dateName = preferredDate }
            guard let dateName, case .date(let due?, _) = PropertyCodec.draft(type: "date", value: properties[dateName]),
                  due < endOfToday else { continue }
            if isDone(properties) { continue }
            tasks.append(TodayTask(id: row.notionID, pageID: row.notionID, title: row.displayTitle, context: nil,
                                   due: due, source: .row(checkbox: checkboxName(properties), status: statusDone(row, properties, context: context))))
        }

        // 最近一週有動過的筆記裡，還沒勾的待辦方塊
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        let recent = (try? context.fetch(FetchDescriptor<PageRecord>(predicate: #Predicate {
            $0.kindRaw == "page" && $0.lastEditedTime > weekAgo
        }))) ?? []
        let pages = Dictionary(recent.filter { !$0.isExcluded && ($0.plainText ?? "").contains("[ ] ") }.map { ($0.notionID, $0) },
                               uniquingKeysWith: { first, _ in first })
        if !pages.isEmpty {
            let ids = Array(pages.keys)
            let blocks = (try? context.fetch(FetchDescriptor<BlockRecord>(predicate: #Predicate {
                $0.type == "to_do" && ids.contains($0.pageID)
            }, sortBy: [SortDescriptor(\.order)]))) ?? []
            for block in blocks {
                guard let raw = JSONValue.decode(block.raw), !BlockWrite.checked(raw), let page = pages[block.pageID] else { continue }
                let text = BlockWrite.richText(raw).plain.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                tasks.append(TodayTask(id: block.key, pageID: block.pageID, title: text, context: page.displayTitle,
                                       due: nil, source: .block(blockID: block.blockID)))
            }
        }

        // 有期限的照日期（逾期在前），筆記裡的待辦放後面
        return tasks.sorted { lhs, rhs in
            switch (lhs.due, rhs.due) {
            case let (a?, b?): a < b
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): false
            }
        }
    }

    private static func isDone(_ properties: [String: JSONValue]) -> Bool {
        for value in properties.values {
            switch value["type"]?.string {
            case "status":
                if let name = value["status"]?["name"]?.string, isDoneName(name) { return true }
            case "checkbox":
                // 只有一個核取方塊欄位時把它當成「完成」
                if value["checkbox"]?.bool == true, properties.values.filter({ $0["type"]?.string == "checkbox" }).count == 1 { return true }
            default: break
            }
        }
        return false
    }

    private static func checkboxName(_ properties: [String: JSONValue]) -> String? {
        let names = properties.keys.filter { properties[$0]?["type"]?.string == "checkbox" }
        return names.count == 1 ? names.first : nil
    }

    private static func statusDone(_ row: PageRecord, _ properties: [String: JSONValue], context: ModelContext) -> (name: String, done: String)? {
        guard let name = properties.keys.sorted().first(where: { properties[$0]?["type"]?.string == "status" }) else { return nil }
        let schema = PageWriter.schema(for: row, context: context)
        guard let option = schema.first(where: { $0.name == name })?.options.first(where: { isDoneName($0.name) }) else { return nil }
        return (name, option.name)
    }

    /// 勾掉一個待辦
    static func complete(_ task: TodayTask, context: ModelContext, outbox: Outbox, sync: SyncEngine) {
        let pageID = task.pageID
        var descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.notionID == pageID })
        descriptor.fetchLimit = 1
        guard let page = try? context.fetch(descriptor).first else { return }
        switch task.source {
        case .block(let blockID):
            EditorStore.toggleTodo(blockID: blockID, page: page, context: context, outbox: outbox, sync: sync)
        case .row(let checkbox, let status):
            if let status {
                let schema = PageWriter.schema(for: page, context: context).filter { $0.name == status.name }
                try? PageWriter.saveProperties(page, schema: schema, drafts: [status.name: .choice(status.done)],
                                               context: context, outbox: outbox, sync: sync)
            } else if let checkbox {
                PageWriter.toggleCheckbox(page, property: checkbox, context: context, outbox: outbox, sync: sync)
            }
        }
    }
}

/// 首頁的待辦卡片
struct TodayTasksCard: View {
    let tasks: [TodayTask]
    var complete: (TodayTask) -> Void

    @Environment(\.openRoute) private var openRoute
    @State private var finished: Set<String> = []
    @State private var expanded = false

    private static let collapsedCount = 5

    private var visible: [TodayTask] {
        expanded ? tasks : Array(tasks.prefix(Self.collapsedCount))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader("今日待辦", systemImage: "checklist") {
                Text(tasks.count.formatted()).foregroundStyle(.secondary).monospacedDigit()
            }
            VStack(spacing: 0) {
                ForEach(visible) { task in
                    row(task)
                    if task.id != visible.last?.id { CardDivider(leading: 34) }
                }
            }
            if tasks.count > Self.collapsedCount {
                Button(expanded ? "收合" : "還有 \((tasks.count - Self.collapsedCount).formatted()) 項") {
                    withAnimation(Motion.snappy) { expanded.toggle() }
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
            }
        }
        .card()
    }

    private func row(_ task: TodayTask) -> some View {
        let done = finished.contains(task.id)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button {
                guard task.canComplete, !done else { return }
                withAnimation(Motion.snappy) { _ = finished.insert(task.id) }
                complete(task)
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(done ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .disabled(!task.canComplete)
            .accessibilityLabel(done ? "已完成" : "標為完成")
            .appFeedback(.success, trigger: done)

            Button { openRoute(.page(task.pageID)) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.body)
                        .strikethrough(done)
                        .foregroundStyle(done ? .secondary : .primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let line = subtitle(task) {
                        Text(line.text)
                            .font(.footnote)
                            .foregroundStyle(line.overdue ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 8)
    }

    private func subtitle(_ task: TodayTask) -> (text: String, overdue: Bool)? {
        if let context = task.context { return ("來自「\(context)」", false) }
        guard let due = task.due else { return nil }
        let calendar = Calendar.current
        if calendar.isDateInToday(due) { return ("今天", false) }
        return ("逾期・\(due.formatted(.dateTime.month().day()))", true)
    }
}
