import Foundation

/// 資料來源的欄位定義（從資料來源物件的 properties 讀）
struct SchemaProperty: Identifiable, Hashable, Sendable {
    struct Option: Hashable, Sendable {
        var name: String
        var color: String
    }

    var id: String
    var name: String
    var type: String
    var options: [Option]

    /// App 裡可以編輯的屬性類型
    static let editableTypes: Set<String> = ["title", "rich_text", "number", "checkbox", "date", "select", "status", "multi_select"]

    var isEditable: Bool { Self.editableTypes.contains(type) }

    static func parse(_ schema: [String: JSONValue]) -> [SchemaProperty] {
        schema.compactMap { name, value -> SchemaProperty? in
            guard let type = value["type"]?.string else { return nil }
            let options = (value[type]?["options"]?.array ?? []).compactMap { option -> Option? in
                guard let name = option["name"]?.string else { return nil }
                return Option(name: name, color: option["color"]?.string ?? "default")
            }
            return SchemaProperty(id: value["id"]?.string ?? name, name: value["name"]?.string ?? name, type: type, options: options)
        }
        .sorted { lhs, rhs in
            if lhs.type == "title" { return rhs.type != "title" }
            if rhs.type == "title" { return false }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    func color(of option: String) -> String {
        options.first { $0.name == option }?.color ?? "default"
    }
}

/// 編輯中的屬性值
enum PropertyDraft: Hashable, Sendable {
    case text(String)
    case number(String)
    case checkbox(Bool)
    case date(Date?, hasTime: Bool)
    case choice(String?)
    case multi([String])
}

/// 屬性值的讀寫：Notion 讀到的格式 ⇄ 編輯中的值 ⇄ 寫回 Notion 的格式
enum PropertyCodec {
    static func draft(type: String, value: JSONValue?) -> PropertyDraft {
        let body = value?[type]
        switch type {
        case "title", "rich_text":
            return .text(RichText(body).plain)
        case "number":
            return .number(body?.double.map { $0.formatted(.number.grouping(.never)) } ?? "")
        case "checkbox":
            return .checkbox(body?.bool ?? false)
        case "date":
            let start = body?["start"]?.string
            return .date(NotionDate.parse(start), hasTime: start.map { !NotionDate.isDateOnly($0) } ?? false)
        case "select", "status":
            return .choice(body?["name"]?.string)
        case "multi_select":
            return .multi((body?.array ?? []).compactMap { $0["name"]?.string })
        default:
            return .text("")
        }
    }

    /// PATCH /pages 的單一屬性值。數字打錯時回傳 nil
    static func write(type: String, draft: PropertyDraft, original: JSONValue?) -> JSONValue? {
        switch (type, draft) {
        case ("title", .text(let text)), ("rich_text", .text(let text)):
            let rich = RichTextEditing.apply(RichText(original?[type]), newText: text)
            return .object([type: .array(RichTextEditing.items(rich))])
        case ("number", .number(let text)):
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return .object(["number": .null]) }
            guard let number = Double(trimmed.replacingOccurrences(of: ",", with: "")) else { return nil }
            return .object(["number": .number(number)])
        case ("checkbox", .checkbox(let on)):
            return .object(["checkbox": .bool(on)])
        case ("date", .date(let date, let hasTime)):
            guard let date else { return .object(["date": .null]) }
            var body: [String: JSONValue] = ["start": .string(dateString(date, hasTime: hasTime))]
            // 原本是期間：結束日還在開始日之後就保留
            if let endString = original?["date"]?["end"]?.string, let end = NotionDate.parse(endString), end >= date {
                body["end"] = .string(endString)
            }
            return .object(["date": .object(body)])
        case ("select", .choice(let name)), ("status", .choice(let name)):
            guard let name else { return .object([type: .null]) }
            return .object([type: .object(["name": .string(name)])])
        case ("multi_select", .multi(let names)):
            return .object(["multi_select": .array(names.map { JSONValue.object(["name": .string($0)]) })])
        default:
            return nil
        }
    }

    /// 本機先套用的樣子（跟 Notion 讀回來的格式一樣，畫面與搜尋直接讀）
    static func read(_ property: SchemaProperty, draft: PropertyDraft, original: JSONValue?) -> JSONValue? {
        guard let written = write(type: property.type, draft: draft, original: original),
              var body = written.object else { return nil }
        let type = property.type
        switch (type, draft) {
        case ("title", _), ("rich_text", _):
            if let items = written[type]?.array {
                body[type] = .array(items.map(withPlainText))
            }
        case ("select", .choice(let name)), ("status", .choice(let name)):
            if let name {
                body[type] = .object(["name": .string(name), "color": .string(property.color(of: name))])
            }
        case ("multi_select", .multi(let names)):
            body[type] = .array(names.map { JSONValue.object(["name": .string($0), "color": .string(property.color(of: $0))]) })
        default:
            break
        }
        body["type"] = .string(type)
        body["id"] = .string(property.id)
        return .object(body)
    }

    private static func withPlainText(_ item: JSONValue) -> JSONValue {
        guard var object = item.object else { return item }
        object["plain_text"] = .string(item["text"]?["content"]?.string ?? "")
        return .object(object)
    }

    /// 只有日期：yyyy-MM-dd（本地時區）；有時間：ISO 8601 含時區
    static func dateString(_ date: Date, hasTime: Bool) -> String {
        if hasTime {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            formatter.timeZone = .current
            return formatter.string(from: date)
        }
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 2000, components.month ?? 1, components.day ?? 1)
    }

    /// 頁面的標題屬性名稱（一般頁面是 "title"）
    static func titlePropertyName(_ properties: [String: JSONValue]) -> String {
        properties.first { $0.value["type"]?.string == "title" }?.key ?? "title"
    }

    /// 只有標題的屬性 JSON（新增頁面、改標題用）
    static func titleWrite(_ title: String) -> JSONValue {
        .object(["title": .array(RichTextEditing.items(RichText(spans: title.isEmpty ? [] : [RichSpan(text: title)])))])
    }

    static func titleRead(_ title: String) -> JSONValue {
        .object([
            "id": .string("title"),
            "type": .string("title"),
            "title": .array(RichTextEditing.items(RichText(spans: title.isEmpty ? [] : [RichSpan(text: title)]), includeReadFields: true)),
        ])
    }
}
