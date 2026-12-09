import Foundation

/// 從 Notion 頁面／資料來源 JSON 取出 App 需要的欄位
struct NotionItem: Sendable, Equatable {
    var id: String
    var kind: PageKind
    var title: String
    var iconEmoji: String?
    var parentID: String?
    var parentKind: ParentKind
    var databaseID: String?
    var url: String?
    var createdTime: Date?
    var lastEditedTime: Date
    var inTrash: Bool
    var properties: JSONValue?

    init?(_ json: JSONValue) {
        guard let rawID = json["id"]?.string else { return nil }
        id = NotionID.normalize(rawID)
        let object = json["object"]?.string ?? "page"
        switch object {
        case "page": kind = .page
        case "data_source": kind = .dataSource
        case "database": kind = .database
        default: return nil
        }
        iconEmoji = json["icon"]?["type"]?.string == "emoji" ? json["icon"]?["emoji"]?.string : nil
        url = json["url"]?.string
        createdTime = NotionDate.parse(json["created_time"]?.string)
        lastEditedTime = NotionDate.parse(json["last_edited_time"]?.string) ?? .distantPast
        inTrash = json["in_trash"]?.bool ?? json["archived"]?.bool ?? false

        let parent = Self.parent(json["parent"])
        parentID = parent.id
        parentKind = parent.kind

        switch kind {
        case .page:
            properties = json["properties"]
            title = Self.pageTitle(json["properties"])
            if parent.kind == .dataSource {
                databaseID = json["parent"]?["database_id"]?.string.map(NotionID.normalize)
            }
        case .dataSource, .database:
            title = RichText(json["title"]).plain
            properties = json["properties"]
            if kind == .dataSource {
                // 資料來源的上層是資料庫；放進工作區樹時用資料庫的上層（通常是頁面）
                databaseID = parent.id
                let dbParent = Self.parent(json["database_parent"])
                if let id = dbParent.id {
                    parentID = id
                    parentKind = dbParent.kind
                } else {
                    parentKind = .database
                }
            }
        }
    }

    static func parent(_ json: JSONValue?) -> (id: String?, kind: ParentKind) {
        guard let type = json?["type"]?.string else { return (nil, .unknown) }
        switch type {
        case "workspace": return (nil, .workspace)
        case "page_id": return (json?["page_id"]?.string.map(NotionID.normalize), .page)
        case "block_id": return (json?["block_id"]?.string.map(NotionID.normalize), .block)
        case "database_id": return (json?["database_id"]?.string.map(NotionID.normalize), .database)
        case "data_source_id": return (json?["data_source_id"]?.string.map(NotionID.normalize), .dataSource)
        default: return (nil, .unknown)
        }
    }

    static func pageTitle(_ properties: JSONValue?) -> String {
        for (_, value) in properties?.object ?? [:] where value["type"]?.string == "title" {
            return RichText(value["title"]).plain
        }
        return ""
    }
}

/// 資料庫列要顯示的屬性值
struct PropertyValue: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case date(start: Date, end: Date?, hasTime: Bool)
        case status(name: String, color: String)
        case select(name: String, color: String)
        case multiSelect([String], colors: [String])
        case checkbox(Bool)
        case text(String)
    }

    var id: String { name }
    var name: String
    var kind: Kind

    /// 只取第一版支援的屬性類型：日期、狀態、選項、多選、核取方塊、文字、數字
    static func parse(_ properties: [String: JSONValue]) -> [PropertyValue] {
        var result: [PropertyValue] = []
        for (name, value) in properties {
            guard let type = value["type"]?.string else { continue }
            let body = value[type]
            switch type {
            case "date":
                guard let startString = body?["start"]?.string, let start = NotionDate.parse(startString) else { continue }
                result.append(PropertyValue(name: name, kind: .date(start: start, end: NotionDate.parse(body?["end"]?.string), hasTime: !NotionDate.isDateOnly(startString))))
            case "status":
                guard let n = body?["name"]?.string else { continue }
                result.append(PropertyValue(name: name, kind: .status(name: n, color: body?["color"]?.string ?? "default")))
            case "select":
                guard let n = body?["name"]?.string else { continue }
                result.append(PropertyValue(name: name, kind: .select(name: n, color: body?["color"]?.string ?? "default")))
            case "multi_select":
                let options = body?.array ?? []
                guard !options.isEmpty else { continue }
                result.append(PropertyValue(name: name, kind: .multiSelect(options.compactMap { $0["name"]?.string }, colors: options.map { $0["color"]?.string ?? "default" })))
            case "checkbox":
                result.append(PropertyValue(name: name, kind: .checkbox(body?.bool ?? false)))
            case "rich_text":
                let text = RichText(body).plain
                guard !text.isEmpty else { continue }
                result.append(PropertyValue(name: name, kind: .text(text)))
            case "number":
                guard let n = body?.double else { continue }
                result.append(PropertyValue(name: name, kind: .text(n.formatted())))
            default: continue
            }
        }
        return result.sorted { $0.sortKey < $1.sortKey }
    }

    private var sortKey: String {
        let rank: Int
        switch kind {
        case .status: rank = 0
        case .date: rank = 1
        case .checkbox: rank = 2
        case .select: rank = 3
        case .multiSelect: rank = 4
        case .text: rank = 5
        }
        return "\(rank)\(name)"
    }

}
