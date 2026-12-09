import CryptoKit
import Foundation

/// 檔案類區塊（圖片、PDF、影片…）的來源
struct FileSource: Hashable, Sendable {
    var url: URL?
    /// Notion 代管的檔案網址約一小時後失效
    var expiry: Date?
    var name: String?

    init(_ json: JSONValue?) {
        let type = json?["type"]?.string ?? "external"
        let file = json?[type]
        url = file?["url"]?.string.flatMap(URL.init(string:))
        expiry = NotionDate.parse(file?["expiry_time"]?.string)
        name = json?["name"]?.string
    }

    var isExpired: Bool { expiry.map { $0 < .now } ?? false }
}

/// 區塊內容。App 不認得的類型一律是 .unsupported，原始 JSON 仍保存在 BlockRecord。
enum BlockContent: Hashable, Sendable {
    case paragraph(RichText)
    case heading(level: Int, text: RichText, toggleable: Bool)
    case bulleted(RichText)
    case numbered(RichText)
    case todo(RichText, checked: Bool)
    case toggle(RichText)
    case quote(RichText)
    case callout(icon: String?, text: RichText)
    case divider
    case code(text: String, language: String, caption: RichText)
    case image(FileSource, caption: RichText)
    case file(kind: String, source: FileSource, caption: RichText)
    case bookmark(url: URL?, caption: RichText)
    case childPage(title: String)
    case childDatabase(title: String)
    case linkToPage(pageID: String?)
    case table(hasColumnHeader: Bool, hasRowHeader: Bool)
    case tableRow(cells: [RichText])
    case equation(String)
    case columnList
    case column
    case syncedBlock
    case unsupported(type: String)
}

/// 畫面用的區塊樹
struct NoteBlock: Identifiable, Hashable, Sendable {
    let id: String
    let type: String
    let content: BlockContent
    let color: String?
    var children: [NoteBlock]

    init(id: String, type: String, content: BlockContent, color: String? = nil, children: [NoteBlock] = []) {
        self.id = id
        self.type = type
        self.content = content
        self.color = color
        self.children = children
    }

    /// 從 Notion 區塊 JSON 解析
    init(json: JSONValue, children: [NoteBlock] = []) {
        let type = json["type"]?.string ?? "unsupported"
        let body = json[type]
        id = NotionID.normalize(json["id"]?.string ?? UUID().uuidString)
        self.type = type
        color = body?["color"]?.string
        self.children = children
        content = Self.parse(type: type, body: body, json: json)
    }

    private static func parse(type: String, body: JSONValue?, json: JSONValue) -> BlockContent {
        let text = RichText(body?["rich_text"])
        let caption = RichText(body?["caption"])
        switch type {
        case "paragraph": return .paragraph(text)
        case "heading_1", "heading_2", "heading_3", "heading_4":
            let level = Int(type.suffix(1)) ?? 3
            return .heading(level: level, text: text, toggleable: body?["is_toggleable"]?.bool ?? false)
        case "bulleted_list_item": return .bulleted(text)
        case "numbered_list_item": return .numbered(text)
        case "to_do": return .todo(text, checked: body?["checked"]?.bool ?? false)
        case "toggle": return .toggle(text)
        case "quote": return .quote(text)
        case "callout":
            let icon = body?["icon"]
            let emoji = icon?["type"]?.string == "emoji" ? icon?["emoji"]?.string : nil
            return .callout(icon: emoji, text: text)
        case "divider": return .divider
        case "code":
            return .code(text: text.plain, language: body?["language"]?.string ?? "plain text", caption: caption)
        case "image": return .image(FileSource(body), caption: caption)
        case "pdf", "file", "video", "audio": return .file(kind: type, source: FileSource(body), caption: caption)
        case "bookmark", "embed", "link_preview":
            return .bookmark(url: body?["url"]?.string.flatMap(URL.init(string:)), caption: caption)
        case "child_page": return .childPage(title: body?["title"]?.string ?? "")
        case "child_database": return .childDatabase(title: body?["title"]?.string ?? "")
        case "link_to_page":
            let t = body?["type"]?.string ?? "page_id"
            return .linkToPage(pageID: body?[t]?.string.map(NotionID.normalize))
        case "table":
            return .table(hasColumnHeader: body?["has_column_header"]?.bool ?? false,
                          hasRowHeader: body?["has_row_header"]?.bool ?? false)
        case "table_row":
            return .tableRow(cells: (body?["cells"]?.array ?? []).map { RichText($0) })
        case "equation": return .equation(body?["expression"]?.string ?? "")
        case "column_list": return .columnList
        case "column": return .column
        case "synced_block": return .syncedBlock
        default: return .unsupported(type: json["block_type"]?.string ?? type)
        }
    }

    /// 這個區塊的子區塊是否屬於別的頁面（不要在這頁遞迴抓）
    static func childrenBelongElsewhere(_ type: String) -> Bool {
        type == "child_page" || type == "child_database"
    }
}

/// 從 BlockRecord 組回區塊樹
enum BlockTree {
    struct Row: Sendable {
        var blockID: String
        var parentBlockID: String?
        var order: Int
        var raw: Data
    }

    static func build(_ rows: [Row]) -> [NoteBlock] {
        var byParent: [String: [Row]] = [:]
        for row in rows { byParent[row.parentBlockID ?? "", default: []].append(row) }
        for key in byParent.keys { byParent[key]?.sort { $0.order < $1.order } }

        func make(_ parent: String, depth: Int) -> [NoteBlock] {
            guard depth < 32 else { return [] }
            return (byParent[parent] ?? []).compactMap { row in
                guard let json = JSONValue.decode(row.raw) else { return nil }
                return NoteBlock(json: json, children: make(row.blockID, depth: depth + 1))
            }
        }
        return make("", depth: 0)
    }
}

/// 區塊樹 → 純文字（搜尋、摘要用）。保留基本結構符號，模型比較看得懂
enum PlainText {
    static func render(_ blocks: [NoteBlock]) -> String {
        var lines: [String] = []
        append(blocks, depth: 0, into: &lines)
        return lines.joined(separator: "\n")
    }

    private static func append(_ blocks: [NoteBlock], depth: Int, into lines: inout [String]) {
        let indent = String(repeating: "  ", count: depth)
        var number = 0
        for block in blocks {
            if case .numbered = block.content { number += 1 } else { number = 0 }
            var line: String?
            switch block.content {
            case .paragraph(let t): line = t.plain
            case .heading(let level, let t, _): line = String(repeating: "#", count: level) + " " + t.plain
            case .bulleted(let t): line = "- " + t.plain
            case .numbered(let t): line = "\(number). " + t.plain
            case .todo(let t, let checked): line = (checked ? "[x] " : "[ ] ") + t.plain
            case .toggle(let t): line = "▸ " + t.plain
            case .quote(let t): line = "> " + t.plain
            case .callout(let icon, let t): line = (icon.map { $0 + " " } ?? "") + t.plain
            case .code(let text, _, _): line = text
            case .image(_, let caption): line = caption.isEmpty ? nil : "（圖片：\(caption.plain)）"
            case .file(_, let source, let caption): line = "（附件：\(caption.isEmpty ? (source.name ?? "") : caption.plain)）"
            case .bookmark(let url, let caption): line = caption.isEmpty ? url?.absoluteString : caption.plain
            case .childPage(let title): line = "（子頁面：\(title)）"
            case .childDatabase(let title): line = "（資料庫：\(title)）"
            case .tableRow(let cells): line = cells.map(\.plain).joined(separator: " | ")
            case .equation(let e): line = e
            case .divider, .linkToPage, .table, .columnList, .column, .syncedBlock, .unsupported: line = nil
            }
            if let line, !line.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.append(indent + line)
            }
            let childDepth: Int
            switch block.content {
            case .columnList, .column, .syncedBlock, .table: childDepth = depth
            default: childDepth = depth + 1
            }
            append(block.children, depth: childDepth, into: &lines)
        }
    }

    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
