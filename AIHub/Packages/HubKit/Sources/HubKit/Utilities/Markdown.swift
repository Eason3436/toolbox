import Foundation

/// 記憶正文的 Markdown 區塊（標題、段落、清單、引言、程式碼、表格、分隔線）。
/// 只拆區塊；行內的粗體、連結等交給畫面用系統的 AttributedString 處理。不執行、不載入任何內容。
public enum MarkdownBlock: Sendable, Hashable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bulletList([MarkdownListItem])
    case numberedList(start: Int, items: [MarkdownListItem])
    case quote(String)
    case code(language: String?, text: String)
    /// 第一列是表頭。
    case table([[String]])
    case rule
}

public struct MarkdownListItem: Sendable, Hashable {
    public var text: String
    /// 縮排層級（0 起）。
    public var depth: Int
    /// 待辦方塊：nil＝不是待辦。
    public var checked: Bool?

    public init(text: String, depth: Int = 0, checked: Bool? = nil) {
        self.text = text
        self.depth = depth
        self.checked = checked
    }
}

public enum MarkdownParser {
    public static func blocks(from source: String) -> [MarkdownBlock] {
        let lines = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var index = 0

        func flushParagraph() {
            let text = paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { blocks.append(.paragraph(text)) }
            paragraph.removeAll()
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 程式碼區塊
            if let fence = fenceMarker(trimmed) {
                flushParagraph()
                let language = String(trimmed.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    body.append(lines[index])
                    index += 1
                }
                index += 1 // 跳過結尾的 fence（沒有結尾就到文件結束）
                blocks.append(.code(language: language.isEmpty ? nil : language, text: body.joined(separator: "\n")))
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                index += 1
                continue
            }

            if let heading = heading(trimmed) {
                flushParagraph()
                blocks.append(heading)
                index += 1
                continue
            }

            if isRule(trimmed) {
                flushParagraph()
                blocks.append(.rule)
                index += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quoted: [String] = []
                while index < lines.count {
                    let current = lines[index].trimmingCharacters(in: .whitespaces)
                    guard current.hasPrefix(">") else { break }
                    var text = current.dropFirst()
                    if text.hasPrefix(" ") { text = text.dropFirst() }
                    quoted.append(String(text))
                    index += 1
                }
                blocks.append(.quote(quoted.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)))
                continue
            }

            if trimmed.hasPrefix("|"), index + 1 < lines.count, isTableSeparator(lines[index + 1]) {
                flushParagraph()
                var rows: [[String]] = [cells(trimmed)]
                index += 2
                while index < lines.count {
                    let current = lines[index].trimmingCharacters(in: .whitespaces)
                    guard current.hasPrefix("|") else { break }
                    rows.append(cells(current))
                    index += 1
                }
                blocks.append(.table(rows))
                continue
            }

            if let first = listItem(line) {
                flushParagraph()
                var items: [MarkdownListItem] = []
                let ordered = first.ordered
                let start = first.number ?? 1
                while index < lines.count {
                    let current = lines[index]
                    if let item = listItem(current) {
                        // 頂層換了清單種類就是另一個清單。
                        if item.item.depth == 0, item.ordered != ordered, !items.isEmpty { break }
                        items.append(item.item)
                        index += 1
                    } else if !current.trimmingCharacters(in: .whitespaces).isEmpty,
                              current.hasPrefix("  ") || current.hasPrefix("\t"),
                              !items.isEmpty {
                        // 縮排的續行接在上一項後面。
                        items[items.count - 1].text += " " + current.trimmingCharacters(in: .whitespaces)
                        index += 1
                    } else {
                        break
                    }
                }
                blocks.append(ordered ? .numberedList(start: start, items: items) : .bulletList(items))
                continue
            }

            paragraph.append(line)
            index += 1
        }
        flushParagraph()
        return blocks
    }

    // MARK: - 判斷

    private static func fenceMarker(_ trimmed: String) -> String? {
        if trimmed.hasPrefix("```") { return "```" }
        if trimmed.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    private static func heading(_ trimmed: String) -> MarkdownBlock? {
        var level = 0
        for character in trimmed {
            guard character == "#" else { break }
            level += 1
        }
        guard (1...6).contains(level) else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.isEmpty || rest.hasPrefix(" ") else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        // 結尾的 # 是裝飾
        while text.hasSuffix("#") { text.removeLast() }
        return .heading(level: level, text: text.trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { $0 != " " }
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-") else { return false }
        return trimmed.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|") { text.removeLast() }
        return text.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private struct ParsedItem {
        var item: MarkdownListItem
        var ordered: Bool
        var number: Int?
    }

    private static func listItem(_ line: String) -> ParsedItem? {
        var indent = 0
        var rest = Substring(line)
        while let first = rest.first, first == " " || first == "\t" {
            indent += first == "\t" ? 4 : 1
            rest = rest.dropFirst()
        }
        guard let marker = rest.first else { return nil }
        var ordered = false
        var number: Int?
        if "-*+".contains(marker) {
            rest = rest.dropFirst()
        } else if marker.isNumber {
            let digits = rest.prefix { $0.isNumber }
            guard digits.count <= 9 else { return nil }
            rest = rest.dropFirst(digits.count)
            guard let punctuation = rest.first, punctuation == "." || punctuation == ")" else { return nil }
            rest = rest.dropFirst()
            ordered = true
            number = Int(digits)
        } else {
            return nil
        }
        guard rest.first == " " || rest.first == "\t" else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        var checked: Bool?
        if text.hasPrefix("[ ] ") || text == "[ ]" {
            checked = false
            text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        } else if text.lowercased().hasPrefix("[x] ") || text.lowercased() == "[x]" {
            checked = true
            text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        }
        return ParsedItem(item: MarkdownListItem(text: text, depth: min(indent / 2, 4), checked: checked), ordered: ordered, number: number)
    }
}

/// Markdown → 純文字（列表預覽、VoiceOver）。
public enum MarkdownText {
    public static func plain(_ markdown: String, limit: Int? = nil) -> String {
        var pieces: [String] = []
        for block in MarkdownParser.blocks(from: markdown) {
            switch block {
            case .heading(_, let text), .paragraph(let text), .quote(let text):
                pieces.append(inline(text))
            case .bulletList(let items), .numberedList(_, let items):
                pieces.append(contentsOf: items.map { inline($0.text) })
            case .code(_, let text):
                pieces.append(text)
            case .table(let rows):
                pieces.append(contentsOf: rows.map { $0.map(inline).joined(separator: " ") })
            case .rule:
                continue
            }
        }
        let joined = pieces
            .joined(separator: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        guard let limit, joined.count > limit else { return joined }
        return String(joined.prefix(limit)) + "…"
    }

    /// 去掉行內記號：`[文字](網址)` 留文字，`**`、`__`、`` ` ``、`~~` 拿掉。
    public static func inline(_ text: String) -> String {
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "!" || character == "[" {
                let start = character == "!" ? text.index(after: index) : index
                if start < text.endIndex, text[start] == "[",
                   let close = text[start...].firstIndex(of: "]") {
                    let afterClose = text.index(after: close)
                    if afterClose < text.endIndex, text[afterClose] == "(",
                       let paren = text[afterClose...].firstIndex(of: ")") {
                        result += text[text.index(after: start)..<close]
                        index = text.index(after: paren)
                        continue
                    }
                }
            }
            if "*_`~".contains(character) {
                index = text.index(after: index)
                continue
            }
            result.append(character)
            index = text.index(after: index)
        }
        return result
    }
}

/// 依日期分組（時間軸用）。沒有時間的放在另一組，不替它們編時間。
public enum DayGrouping {
    public struct Day<Item: Sendable>: Sendable {
        /// 這一天的開始（依傳入的時區）。
        public var start: Date
        public var items: [Item]
    }

    public static func group<Item: Sendable>(
        _ items: [Item],
        date: (Item) -> Date?,
        calendar: Calendar,
        newestFirst: Bool = true
    ) -> (days: [Day<Item>], undated: [Item]) {
        var buckets: [Date: [(Date, Item)]] = [:]
        var undated: [Item] = []
        for item in items {
            guard let when = date(item) else {
                undated.append(item)
                continue
            }
            buckets[calendar.startOfDay(for: when), default: []].append((when, item))
        }
        let days = buckets
            .map { start, entries in
                Day(start: start, items: entries
                    .sorted { newestFirst ? $0.0 > $1.0 : $0.0 < $1.0 }
                    .map(\.1))
            }
            .sorted { newestFirst ? $0.start > $1.start : $0.start < $1.start }
        return (days, undated)
    }
}
