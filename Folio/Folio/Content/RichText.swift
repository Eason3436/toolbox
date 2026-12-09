import Foundation
import SwiftUI

/// 一段 Notion rich text（文字、提及、方程式），保留格式。
struct RichSpan: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case text, mention, equation }

    var kind: Kind = .text
    var text: String
    var href: String?
    var bold = false
    var italic = false
    var strikethrough = false
    var underline = false
    var code = false
    var color = "default"
    /// 提及頁面／資料庫時的 ID（點了在 App 裡打開）
    var mentionedPageID: String?
    /// 提及、方程式的原始 JSON：寫回 Notion 時原樣保留
    var raw: JSONValue?
}

struct RichText: Hashable, Sendable {
    var spans: [RichSpan]

    static let empty = RichText(spans: [])

    init(spans: [RichSpan]) { self.spans = spans }

    init(_ json: JSONValue?) {
        spans = (json?.array ?? []).map(Self.span)
    }

    var plain: String { spans.map(\.text).joined() }
    var isEmpty: Bool { plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private static func span(_ item: JSONValue) -> RichSpan {
        let a = item["annotations"]
        var span = RichSpan(text: item["plain_text"]?.string ?? item["text"]?["content"]?.string ?? "")
        span.href = item["href"]?.string ?? item["text"]?["link"]?["url"]?.string
        if item["type"]?.string != "text" { span.raw = item }
        span.bold = a?["bold"]?.bool ?? false
        span.italic = a?["italic"]?.bool ?? false
        span.strikethrough = a?["strikethrough"]?.bool ?? false
        span.underline = a?["underline"]?.bool ?? false
        span.code = a?["code"]?.bool ?? false
        span.color = a?["color"]?.string ?? "default"
        switch item["type"]?.string {
        case "mention":
            span.kind = .mention
            let mention = item["mention"]
            switch mention?["type"]?.string {
            case "page": span.mentionedPageID = mention?["page"]?["id"]?.string.map(NotionID.normalize)
            case "database": span.mentionedPageID = mention?["database"]?["id"]?.string.map(NotionID.normalize)
            default: break
            }
        case "equation":
            span.kind = .equation
            span.text = item["equation"]?["expression"]?.string ?? span.text
            span.code = true
        default: break
        }
        return span
    }

    /// 轉成 SwiftUI Text 能直接顯示的 AttributedString
    func attributed() -> AttributedString {
        var result = AttributedString()
        for span in spans {
            var piece = AttributedString(span.text)
            var intent: InlinePresentationIntent = []
            if span.bold { intent.insert(.stronglyEmphasized) }
            if span.italic { intent.insert(.emphasized) }
            if span.code { intent.insert(.code) }
            if span.strikethrough { intent.insert(.strikethrough) }
            if !intent.isEmpty { piece.inlinePresentationIntent = intent }
            if span.underline { piece.underlineStyle = .single }
            if let pageID = span.mentionedPageID {
                piece.link = AppLink.page(pageID)
            } else if let href = span.href, let url = URL(string: href) {
                piece.link = AppLink.rewrite(url)
            }
            if let colors = NotionColor.colors(span.color) {
                if let fg = colors.0 { piece.foregroundColor = fg }
                if let bg = colors.1 { piece.backgroundColor = bg }
            }
            if span.code {
                piece.backgroundColor = piece.backgroundColor ?? Color.secondary.opacity(0.12)
            }
            result += piece
        }
        return result
    }
}

/// App 內部連結：folio://page/<id>。Notion 網址指到頁面時也改成在 App 裡打開。
enum AppLink {
    static let scheme = "folio"

    static func page(_ id: String) -> URL {
        URL(string: "\(scheme)://page/\(id)")!
    }

    static func pageID(from url: URL) -> String? {
        guard url.scheme == scheme, url.host() == "page" else { return nil }
        return url.pathComponents.last.map(NotionID.normalize)
    }

    /// notion.so／notion.site 的頁面網址改成 App 內連結；其他網址不動
    static func rewrite(_ url: URL) -> URL {
        if url.scheme == nil || url.host() == nil, url.path().hasPrefix("/"), let id = NotionID.fromURLOrID(url.path()) {
            return page(id)
        }
        if let host = url.host()?.lowercased(), host.hasSuffix("notion.so") || host.hasSuffix("notion.site") || host.hasSuffix("notion.com"),
           let id = NotionID.fromURLOrID(url.path()) {
            return page(id)
        }
        return url
    }
}

/// Notion 的顏色名稱 → 介面顏色（文字色、底色）
enum NotionColor {
    static func colors(_ name: String) -> (Color?, Color?)? {
        guard name != "default" else { return nil }
        if name.hasSuffix("_background") {
            let base = String(name.dropLast("_background".count))
            return (nil, tint(base).opacity(0.16))
        }
        return (tint(name), nil)
    }

    static func tint(_ name: String) -> Color {
        switch name {
        case "gray": .gray
        case "brown": .brown
        case "orange": .orange
        case "yellow": .yellow
        case "green": .green
        case "blue": .blue
        case "purple": .purple
        case "pink": .pink
        case "red": .red
        default: .primary
        }
    }

    static func background(_ name: String?) -> Color? {
        guard let name, name.hasSuffix("_background") else { return nil }
        return tint(String(name.dropLast("_background".count))).opacity(0.12)
    }
}
