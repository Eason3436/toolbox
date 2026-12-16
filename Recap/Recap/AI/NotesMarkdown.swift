import Foundation

/// 把 App 的課堂筆記 HTML（`RichNotes` 產生或匯入的）轉成 Markdown，給 AI Hub 存、搜尋用。
/// 只認筆記用到的那幾種標籤；導覽列（nav）和章節編號（span.num）拿掉。只用 Foundation（Linux 也能測）。
enum NotesMarkdown {
    /// 轉換規則改了就加 1：版本會寫進 `lecture_note_version`，內容變了才會重新同步
    static let version = 1

    static func fromHTML(_ html: String) -> String {
        var converter = Converter()
        for token in tokenize(html) { converter.consume(token) }
        return converter.finish()
    }

    // MARK: - 斷詞

    enum Token: Equatable {
        case text(String)
        case open(name: String, attributes: String)
        case close(name: String)
    }

    static func tokenize(_ html: String) -> [Token] {
        var tokens: [Token] = []
        var text = ""
        var index = html.startIndex
        func flushText() {
            if !text.isEmpty { tokens.append(.text(text)); text = "" }
        }
        while index < html.endIndex {
            let char = html[index]
            guard char == "<" else {
                text.append(char)
                index = html.index(after: index)
                continue
            }
            // 註解
            if html[index...].hasPrefix("<!--") {
                flushText()
                if let end = html.range(of: "-->", range: index..<html.endIndex) {
                    index = end.upperBound
                } else {
                    index = html.endIndex
                }
                continue
            }
            guard let close = html[index...].firstIndex(of: ">") else {
                text.append(contentsOf: html[index...])
                break
            }
            let inner = html[html.index(after: index)..<close].trimmingCharacters(in: .whitespacesAndNewlines)
            index = html.index(after: close)
            guard let first = inner.first, first == "/" || first.isLetter else {
                // 不是標籤（例如「a < b」）：當文字
                text.append("<" + inner + ">")
                continue
            }
            flushText()
            if first == "/" {
                let name = inner.dropFirst().prefix { $0.isLetter || $0.isNumber }.lowercased()
                tokens.append(.close(name: name))
            } else {
                let name = inner.prefix { $0.isLetter || $0.isNumber }.lowercased()
                var attributes = String(inner.dropFirst(name.count))
                let selfClosing = attributes.hasSuffix("/")
                if selfClosing { attributes.removeLast() }
                tokens.append(.open(name: name, attributes: attributes))
                if selfClosing || voidTags.contains(name) { tokens.append(.close(name: name)) }
            }
        }
        flushText()
        return tokens
    }

    private static let voidTags: Set<String> = ["br", "hr", "img", "meta", "link", "input", "wbr"]

    static func className(_ attributes: String) -> [String] {
        for quote in ["\"", "'"] {
            guard let start = attributes.range(of: "class=" + quote) else { continue }
            let rest = attributes[start.upperBound...]
            guard let end = rest.range(of: quote) else { continue }
            return rest[..<end.lowerBound].split(separator: " ").map(String.init)
        }
        return []
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if char == "&", let semi = text[index...].prefix(12).firstIndex(of: ";") {
                let name = String(text[text.index(after: index)..<semi])
                if let decoded = entity(name) {
                    out.append(decoded)
                    index = text.index(after: semi)
                    continue
                }
            }
            out.append(char)
            index = text.index(after: index)
        }
        return out
    }

    private static func entity(_ name: String) -> String? {
        switch name {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos", "#39": return "'"
        case "nbsp": return " "
        default: break
        }
        if name.hasPrefix("#x") || name.hasPrefix("#X"), let value = UInt32(name.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(value) {
            return String(Character(scalar))
        }
        if name.hasPrefix("#"), let value = UInt32(name.dropFirst()), let scalar = Unicode.Scalar(value) {
            return String(Character(scalar))
        }
        return nil
    }

    // MARK: - 轉換

    private struct ListLevel {
        var ordered: Bool
        var counter = 0
    }

    private struct Converter {
        var blocks: [String] = []
        var line = ""
        var prefix = ""
        var lists: [ListLevel] = []
        /// 在這些標籤裡的內容不輸出（nav、章節編號、script、style）
        var skipStack: [String] = []
        var table: [[String]]?
        var row: [String]?
        var cell: String?
        var statDepth = 0
        var preDepth = 0

        mutating func consume(_ token: Token) {
            if let skipping = skipStack.last {
                switch token {
                case .open(let name, _) where name == skipping: skipStack.append(name)
                case .close(let name) where name == skipping: skipStack.removeLast()
                default: break
                }
                return
            }
            switch token {
            case .text(let raw):
                var text = NotesMarkdown.decodeEntities(raw)
                if preDepth == 0 {
                    text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                }
                append(text)
            case .open(let name, let attributes):
                open(name, classes: NotesMarkdown.className(attributes))
            case .close(let name):
                close(name)
            }
        }

        mutating func append(_ text: String) {
            if cell != nil {
                cell! += text
                return
            }
            if line.isEmpty, preDepth == 0 {
                // 行首的空白不要
                let trimmed = String(text.drop { $0 == " " })
                if trimmed.isEmpty { return }
                line = trimmed
            } else {
                line += text
            }
        }

        mutating func open(_ name: String, classes: [String]) {
            switch name {
            case "nav", "script", "style", "head", "button":
                skipStack.append(name)
            case "span" where classes.contains("num"):
                skipStack.append(name)
            case "h1", "h2", "h3", "h4", "h5", "h6":
                flush()
                let level = Int(name.dropFirst()) ?? 2
                prefix = String(repeating: "#", count: level) + " "
            case "p", "header", "section", "aside", "blockquote", "figure", "figcaption", "dl", "dt", "dd":
                flush()
            case "div":
                flush()
                if classes.contains("stat") {
                    statDepth += 1
                    prefix = "- "
                }
            case "ul", "ol":
                flush()
                lists.append(ListLevel(ordered: name == "ol"))
            case "li":
                flush()
                let indent = String(repeating: "  ", count: max(0, lists.count - 1))
                if lists.isEmpty {
                    prefix = "- "
                } else {
                    lists[lists.count - 1].counter += 1
                    let level = lists[lists.count - 1]
                    prefix = indent + (level.ordered ? "\(level.counter). " : "- ")
                }
            case "table":
                flush()
                table = []
            case "tr":
                row = []
            case "td", "th":
                cell = ""
            case "br":
                if cell != nil { cell! += " " } else { flush() }
            case "hr":
                flush()
                blocks.append("---")
            case "pre":
                flush()
                preDepth += 1
                blocks.append("```")
            case "strong", "b":
                append("**")
            case "em", "i":
                append("*")
            case "code":
                if preDepth == 0 { append("`") }
            case "span":
                // 數字卡：<b>數字</b><span>說明</span> → 「**數字**：說明」
                if statDepth > 0, !line.isEmpty { append("：") }
            default:
                break
            }
        }

        mutating func close(_ name: String) {
            switch name {
            case "h1", "h2", "h3", "h4", "h5", "h6", "p", "li", "header", "section", "aside", "blockquote",
                 "figure", "figcaption", "dl", "dt", "dd":
                flush()
            case "div":
                flush()
                if statDepth > 0 { statDepth -= 1 }
            case "ul", "ol":
                flush()
                if !lists.isEmpty { lists.removeLast() }
            case "td", "th":
                if let text = cell {
                    let clean = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "|", with: "\\|")
                    row?.append(clean)
                }
                cell = nil
            case "tr":
                if let row, !row.isEmpty { table?.append(row) }
                row = nil
            case "table":
                emitTable()
            case "pre":
                flush()
                blocks.append("```")
                if preDepth > 0 { preDepth -= 1 }
            case "strong", "b":
                append("**")
            case "em", "i":
                append("*")
            case "code":
                if preDepth == 0 { append("`") }
            default:
                break
            }
        }

        mutating func flush() {
            let text = preDepth > 0 ? line : line.trimmingCharacters(in: .whitespaces)
            // 空的粗體／斜體記號不要留
            let meaningful = text.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespaces)
            if !meaningful.isEmpty {
                blocks.append(prefix + text)
            }
            line = ""
            prefix = ""
        }

        mutating func emitTable() {
            defer { table = nil; row = nil; cell = nil }
            guard let rows = table, !rows.isEmpty else { return }
            let width = rows.map(\.count).max() ?? 0
            guard width > 0 else { return }
            func render(_ cells: [String]) -> String {
                let padded = cells + Array(repeating: "", count: width - cells.count)
                return "| " + padded.joined(separator: " | ") + " |"
            }
            var lines = [render(rows[0]), "|" + Array(repeating: " --- |", count: width).joined()]
            lines += rows.dropFirst().map(render)
            blocks.append(lines.joined(separator: "\n"))
        }

        mutating func finish() -> String {
            flush()
            var out: [String] = []
            for block in blocks {
                // 清單項目連在一起，其他區塊之間空一行
                let isItem = block.hasPrefix("- ") || block.hasPrefix("  ") || block.first?.isNumber == true && block.contains(". ")
                let previousIsItem = out.last.map { $0.hasPrefix("- ") || $0.hasPrefix("  ") || $0.first?.isNumber == true && $0.contains(". ") } ?? false
                if !out.isEmpty, !(isItem && previousIsItem) { out.append("") }
                out.append(block)
            }
            return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
