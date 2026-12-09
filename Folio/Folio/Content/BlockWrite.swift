import Foundation

/// 區塊的寫入格式：哪些區塊能在 App 裡編輯、更新／新增時送給 Notion 的 JSON、本機先套用的 JSON。
///
/// 只編輯文字類區塊的 rich_text 與 checked。其他欄位（顏色、圖示、子區塊）不送，Notion 會保持原樣；
/// App 不認得的區塊一律不改。
enum BlockWrite {
    /// 可以在 App 裡改文字的區塊類型
    static let editableTypes: Set<String> = [
        "paragraph", "heading_1", "heading_2", "heading_3", "heading_4",
        "bulleted_list_item", "numbered_list_item", "to_do", "toggle", "quote", "callout",
    ]

    /// 可以新建或「轉換成」的類型（全部是 Notion API 能建立的基本區塊）
    static let creatableTypes: [String] = [
        "paragraph", "heading_1", "heading_2", "heading_3",
        "bulleted_list_item", "numbered_list_item", "to_do", "quote",
    ]

    /// 欄位、同步區塊這類容器：編輯時直接編輯裡面的區塊
    static let transparentTypes: Set<String> = ["column_list", "column"]

    static func isEditable(_ type: String) -> Bool { editableTypes.contains(type) }

    /// 按 Enter 時，新區塊沿用同一種類型（清單、待辦）；其他變成一般段落
    static func continues(_ type: String) -> Bool {
        ["bulleted_list_item", "numbered_list_item", "to_do"].contains(type)
    }

    static func label(_ type: String) -> String {
        switch type {
        case "paragraph": "文字"
        case "heading_1": "大標題"
        case "heading_2": "中標題"
        case "heading_3": "小標題"
        case "heading_4": "標題 4"
        case "bulleted_list_item": "項目清單"
        case "numbered_list_item": "編號清單"
        case "to_do": "待辦"
        case "toggle": "摺疊"
        case "quote": "引用"
        case "callout": "提示"
        default: type
        }
    }

    static func symbol(_ type: String) -> String {
        switch type {
        case "paragraph": "text.alignleft"
        case "heading_1": "textformat.size.larger"
        case "heading_2": "textformat.size"
        case "heading_3": "textformat.size.smaller"
        case "bulleted_list_item": "list.bullet"
        case "numbered_list_item": "list.number"
        case "to_do": "checklist"
        case "quote": "text.quote"
        default: "square.dashed"
        }
    }

    // MARK: - 讀

    static func richText(_ raw: JSONValue) -> RichText {
        let type = raw["type"]?.string ?? ""
        return RichText(raw[type]?["rich_text"])
    }

    static func checked(_ raw: JSONValue) -> Bool {
        raw["to_do"]?["checked"]?.bool ?? false
    }

    /// 比對內容用的指紋：類型＋文字＋勾選。偵測衝突、確認寫入有沒有成功都用它
    static func fingerprint(_ raw: JSONValue) -> String {
        let type = raw["type"]?.string ?? ""
        let checked = type == "to_do" ? (checked(raw) ? "|x" : "|o") : ""
        return type + "|" + richText(raw).plain + checked
    }

    // MARK: - 寫

    /// PATCH /blocks/{id} 的內容
    static func updatePayload(type: String, rich: RichText, checked: Bool) -> JSONValue {
        var body: [String: JSONValue] = ["rich_text": .array(RichTextEditing.items(rich))]
        if type == "to_do" { body["checked"] = .bool(checked) }
        return .object([type: .object(body)])
    }

    /// 本機先套用：只換掉 rich_text／checked，其他欄位原樣保留
    static func localRaw(updating raw: JSONValue, rich: RichText, checked: Bool) -> JSONValue {
        guard var object = raw.object, let type = raw["type"]?.string else { return raw }
        var body = object[type]?.object ?? [:]
        body["rich_text"] = .array(RichTextEditing.items(rich, includeReadFields: true))
        if type == "to_do" { body["checked"] = .bool(checked) }
        object[type] = .object(body)
        object["last_edited_time"] = .string(NotionDate.string(.now))
        return .object(object)
    }

    /// 新增區塊時送給 Notion 的 JSON
    static func newBlock(type: String, rich: RichText, checked: Bool = false) -> JSONValue {
        var body: [String: JSONValue] = ["rich_text": .array(RichTextEditing.items(rich))]
        if type == "to_do" { body["checked"] = .bool(checked) }
        return .object(["object": .string("block"), "type": .string(type), type: .object(body)])
    }

    /// 新增區塊在本機的樣子（還沒送出前畫面就讀這個）
    static func newLocalRaw(id: String, type: String, rich: RichText, checked: Bool = false) -> JSONValue {
        var body: [String: JSONValue] = [
            "rich_text": .array(RichTextEditing.items(rich, includeReadFields: true)),
            "color": .string("default"),
        ]
        if type == "to_do" { body["checked"] = .bool(checked) }
        let now = JSONValue.string(NotionDate.string(.now))
        return .object([
            "object": .string("block"),
            "id": .string(id),
            "type": .string(type),
            type: .object(body),
            "has_children": .bool(false),
            "in_trash": .bool(false),
            "created_time": now,
            "last_edited_time": now,
        ])
    }

    /// 從本機的區塊 JSON 重新組出新增用的 JSON（還沒送出的新區塊又被修改時）
    static func newBlock(fromLocal raw: JSONValue) -> JSONValue {
        let type = raw["type"]?.string ?? "paragraph"
        return newBlock(type: type, rich: richText(raw), checked: checked(raw))
    }
}
