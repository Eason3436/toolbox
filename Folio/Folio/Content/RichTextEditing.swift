import Foundation

/// 編輯 rich text 的規則：
/// - 只改動真的變了的那一段，前後沒動到的片段（粗體、顏色、連結、提及）原樣保留
/// - 新打的字沿用前一個字的格式，但不沿用連結、不變成提及
/// - 提及或方程式被切開時，剩下的部分變成一般文字（提及保留連結），不會整段丟掉
/// - 寫回 Notion 時，每段文字不超過 Notion 的 2000 字限制
enum RichTextEditing {
    /// 每個文字物件最多幾個字（Notion 上限 2000，用 UTF-16 算，留一些餘裕）
    static let maxItemLength = 1800

    // MARK: - 編輯

    /// 把整段文字換成 newText，盡量保留原本的格式
    static func apply(_ rich: RichText, newText: String) -> RichText {
        let old = characters(rich)
        let new = Array(newText)
        if old == new { return rich }
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
            suffix += 1
        }
        let inserted = String(new[prefix..<(new.count - suffix)])

        var spans = slice(rich, from: 0, to: prefix).spans
        if !inserted.isEmpty {
            let template = span(of: rich, at: prefix > 0 ? prefix - 1 : prefix)
            spans.append(plainSpan(inserted, like: template))
        }
        spans.append(contentsOf: slice(rich, from: old.count - suffix, to: old.count).spans)
        return normalized(RichText(spans: spans))
    }

    /// 在第 offset 個字切成兩段（Enter 換行成新區塊）
    static func split(_ rich: RichText, at offset: Int) -> (RichText, RichText) {
        let count = characters(rich).count
        let point = min(max(offset, 0), count)
        return (normalized(slice(rich, from: 0, to: point)), normalized(slice(rich, from: point, to: count)))
    }

    /// 接在後面（在區塊開頭按刪除，和上一個區塊合併）
    static func concat(_ a: RichText, _ b: RichText) -> RichText {
        normalized(RichText(spans: a.spans + b.spans))
    }

    static func characterCount(_ rich: RichText) -> Int { characters(rich).count }

    // MARK: - 寫回 Notion 的格式

    /// Notion API 接受的 rich_text 陣列。includeReadFields 為 true 時加上 plain_text、href，存在本機讓畫面直接讀
    static func items(_ rich: RichText, includeReadFields: Bool = false) -> [JSONValue] {
        var result: [JSONValue] = []
        for span in normalized(rich).spans {
            result.append(contentsOf: items(for: span, includeReadFields: includeReadFields))
        }
        return result
    }

    private static func items(for span: RichSpan, includeReadFields: Bool) -> [JSONValue] {
        let annotations = JSONValue.object([
            "bold": .bool(span.bold),
            "italic": .bool(span.italic),
            "strikethrough": .bool(span.strikethrough),
            "underline": .bool(span.underline),
            "code": .bool(span.code),
            "color": .string(span.color),
        ])

        switch span.kind {
        case .mention:
            if let mention = writableMention(span.raw?["mention"]) {
                var item: [String: JSONValue] = ["type": .string("mention"), "mention": mention, "annotations": annotations]
                if includeReadFields {
                    item["plain_text"] = .string(span.text)
                    if let href = span.href { item["href"] = .string(href) }
                }
                return [.object(item)]
            }
        case .equation:
            var item: [String: JSONValue] = [
                "type": .string("equation"),
                "equation": .object(["expression": .string(span.text)]),
                "annotations": annotations,
            ]
            if includeReadFields { item["plain_text"] = .string(span.text) }
            return [.object(item)]
        case .text:
            break
        }

        // 一般文字（含寫不回去的提及：變成文字＋連結）
        let link = validLink(span.href)
        return chunks(span.text).map { piece in
            var text: [String: JSONValue] = ["content": .string(piece)]
            if let link {
                text["link"] = JSONValue.object(["url": JSONValue.string(link)])
            } else {
                text["link"] = JSONValue.null
            }
            var item: [String: JSONValue] = ["type": .string("text"), "text": .object(text), "annotations": annotations]
            if includeReadFields {
                item["plain_text"] = .string(piece)
                item["href"] = link.map { JSONValue.string($0) } ?? JSONValue.null
            }
            return .object(item)
        }
    }

    /// 寫得回去的提及：頁面、資料庫、日期、使用者。其他（連結預覽等）回傳 nil，改成文字＋連結
    private static func writableMention(_ mention: JSONValue?) -> JSONValue? {
        guard let mention, let type = mention["type"]?.string else { return nil }
        switch type {
        case "page", "database", "user":
            guard let id = mention[type]?["id"]?.string else { return nil }
            return .object(["type": .string(type), type: .object(["id": .string(id)])])
        case "date":
            guard let date = mention["date"], date["start"]?.string != nil else { return nil }
            var clean: [String: JSONValue] = ["start": date["start"] ?? .null]
            if let end = date["end"], !end.isNull { clean["end"] = end }
            return .object(["type": .string("date"), "date": .object(clean)])
        default:
            return nil
        }
    }

    private static func validLink(_ href: String?) -> String? {
        guard let href, !href.isEmpty else { return nil }
        if href.hasPrefix("/") { return href }
        guard let url = URL(string: href), let scheme = url.scheme?.lowercased(), ["http", "https", "mailto", "tel"].contains(scheme) else { return nil }
        return href
    }

    /// 依 UTF-16 長度切段，不切開一個字
    static func chunks(_ text: String) -> [String] {
        guard text.utf16.count > maxItemLength else { return [text] }
        var result: [String] = []
        var current = ""
        var length = 0
        for character in text {
            let size = String(character).utf16.count
            if length + size > maxItemLength {
                result.append(current)
                current = ""
                length = 0
            }
            current.append(character)
            length += size
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    // MARK: - 內部

    private static func characters(_ rich: RichText) -> [Character] {
        rich.spans.flatMap { Array($0.text) }
    }

    /// 取 [from, to) 這段字。完整保留的片段原樣留下；被切開的提及、方程式變成文字
    static func slice(_ rich: RichText, from: Int, to: Int) -> RichText {
        guard from < to else { return .empty }
        var result: [RichSpan] = []
        var offset = 0
        for span in rich.spans {
            let chars = Array(span.text)
            let start = offset
            let end = offset + chars.count
            offset = end
            let a = max(start, from)
            let b = min(end, to)
            guard a < b else { continue }
            if a == start, b == end {
                result.append(span)
            } else {
                var piece = span
                piece.text = String(chars[(a - start)..<(b - start)])
                if piece.kind != .text {
                    piece.kind = .text
                    piece.mentionedPageID = nil
                    piece.raw = nil
                }
                result.append(piece)
            }
        }
        return RichText(spans: result)
    }

    private static func span(of rich: RichText, at index: Int) -> RichSpan? {
        var offset = 0
        for span in rich.spans {
            let count = span.text.count
            if index < offset + count { return span }
            offset += count
        }
        return rich.spans.last
    }

    /// 新打的字：沿用格式，不沿用連結與提及
    private static func plainSpan(_ text: String, like template: RichSpan?) -> RichSpan {
        var span = RichSpan(text: text)
        guard let template else { return span }
        span.bold = template.bold
        span.italic = template.italic
        span.strikethrough = template.strikethrough
        span.underline = template.underline
        span.code = template.kind == .equation ? false : template.code
        span.color = template.color
        return span
    }

    /// 去掉空片段，合併格式相同的相鄰文字
    static func normalized(_ rich: RichText) -> RichText {
        var result: [RichSpan] = []
        for span in rich.spans where !span.text.isEmpty {
            if span.kind == .text, let last = result.last, last.kind == .text, sameStyle(last, span) {
                result[result.count - 1].text += span.text
                result[result.count - 1].raw = nil
            } else {
                var copy = span
                if copy.kind == .text { copy.raw = nil }
                result.append(copy)
            }
        }
        return RichText(spans: result)
    }

    private static func sameStyle(_ a: RichSpan, _ b: RichSpan) -> Bool {
        a.bold == b.bold && a.italic == b.italic && a.strikethrough == b.strikethrough
            && a.underline == b.underline && a.code == b.code && a.color == b.color && a.href == b.href
    }
}
