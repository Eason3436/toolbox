import SwiftData
import UIKit
import SwiftUI

/// 一串同層區塊。編號清單的序號在這裡算（連續的 numbered_list_item 才接續）
struct BlockList: View {
    let blocks: [NoteBlock]
    let depth: Int

    private var numbered: [(NoteBlock, Int)] {
        var result: [(NoteBlock, Int)] = []
        var counter = 0
        for block in blocks {
            if case .numbered = block.content { counter += 1 } else { counter = 0 }
            result.append((block, counter))
        }
        return result
    }

    var body: some View {
        if depth == 0 {
            LazyVStack(alignment: .leading, spacing: Metrics.blockSpacing) { rows }
        } else {
            VStack(alignment: .leading, spacing: Metrics.blockSpacing) { rows }
        }
    }

    private var rows: some View {
        ForEach(numbered, id: \.0.id) { block, number in
            BlockView(block: block, number: number, depth: depth)
        }
    }
}

/// 一個區塊
struct BlockView: View {
    let block: NoteBlock
    var number = 0
    let depth: Int

    @Environment(\.openRoute) private var openRoute
    @Environment(\.toggleTodo) private var toggleTodo

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.blockSpacing) {
            main
            if !block.children.isEmpty, !handlesOwnChildren {
                BlockList(blocks: block.children, depth: depth + 1)
                    .padding(.leading, childIndent)
            }
        }
    }

    /// 自己畫子區塊的類型（摺疊、表格、欄位、引用、提示）
    private var handlesOwnChildren: Bool {
        switch block.content {
        case .toggle, .table, .columnList, .column, .syncedBlock, .quote, .callout: true
        case .heading(_, _, let toggleable): toggleable
        default: false
        }
    }

    private var childIndent: CGFloat {
        switch block.content {
        case .paragraph: Metrics.indent * 0.8
        default: Metrics.indent
        }
    }

    @ViewBuilder
    private var main: some View {
        switch block.content {
        case .paragraph(let text):
            if text.isEmpty {
                Color.clear.frame(height: 6)
            } else {
                RichTextView(text: text, color: block.color)
            }
        case .heading(let level, let text, let toggleable):
            if toggleable {
                ToggleBlock(title: text, children: block.children, depth: depth, font: Typography.heading(level))
                    .padding(.top, level == 1 ? 16 : 10)
            } else {
                RichTextView(text: text, color: block.color, font: Typography.heading(level))
                    .padding(.top, level == 1 ? 16 : 10)
                    .accessibilityAddTraits(.isHeader)
            }
        case .bulleted(let text):
            ListItem(marker: Text(depth % 2 == 0 ? "•" : "◦").fontWeight(.bold)) {
                RichTextView(text: text, color: block.color)
            }
        case .numbered(let text):
            ListItem(marker: Text("\(number).").monospacedDigit()) {
                RichTextView(text: text, color: block.color)
            }
        case .todo(let text, let checked):
            ListItem(marker: TodoMarker(checked: checked, blockID: block.id, toggle: toggleTodo)) {
                RichTextView(text: text, color: block.color)
                    .foregroundStyle(checked ? .secondary : .primary)
                    .strikethrough(checked, color: .secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(checked ? "已完成" : "未完成")
        case .toggle(let text):
            ToggleBlock(title: text, children: block.children, depth: depth, font: Typography.body)
        case .quote(let text):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5).fill(.primary.opacity(0.7)).frame(width: 3)
                VStack(alignment: .leading, spacing: Metrics.blockSpacing) {
                    RichTextView(text: text, color: block.color)
                    if !block.children.isEmpty { BlockList(blocks: block.children, depth: depth + 1) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 2)
        case .callout(let icon, let text):
            HStack(alignment: .top, spacing: 10) {
                Text(icon ?? "💡")
                VStack(alignment: .leading, spacing: Metrics.blockSpacing) {
                    RichTextView(text: text, color: nil)
                    if !block.children.isEmpty { BlockList(blocks: block.children, depth: depth + 1) }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(NotionColor.background(block.color) ?? Color.secondary.opacity(0.08), in: .rect(cornerRadius: Metrics.smallCorner))
        case .divider:
            Divider().padding(.vertical, 8)
        case .code(let text, let language, let caption):
            CodeBlockView(code: text, language: language, caption: caption)
        case .image(let source, let caption):
            ImageBlockView(blockID: block.id, source: source, caption: caption)
        case .file(let kind, let source, let caption):
            AttachmentRow(kind: kind, source: source, caption: caption)
        case .bookmark(let url, let caption):
            BookmarkRow(url: url, caption: caption)
        case .childPage(let title):
            LinkedPageRow(title: title.isEmpty ? "未命名" : title, systemImage: "doc.text") { openRoute(.page(block.id)) }
        case .childDatabase(let title):
            LinkedPageRow(title: title.isEmpty ? "未命名資料庫" : title, systemImage: "tablecells") {
                openRoute(Route(kind: .database, id: block.id))
            }
        case .linkToPage(let pageID):
            if let pageID { LinkToPageRow(pageID: pageID) }
        case .table(let hasColumnHeader, let hasRowHeader):
            TableBlockView(rows: block.children, hasColumnHeader: hasColumnHeader, hasRowHeader: hasRowHeader)
        case .tableRow:
            EmptyView()
        case .equation(let expression):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(expression).font(.system(.body, design: .monospaced))
            }
        case .columnList:
            // iPhone 寬度不夠：欄位改成上下排
            VStack(alignment: .leading, spacing: 14) {
                ForEach(block.children) { column in
                    BlockList(blocks: column.children, depth: depth)
                }
            }
        case .column, .syncedBlock:
            BlockList(blocks: block.children, depth: depth)
        case .unsupported(let type):
            UnsupportedBlockView(type: type)
        }
    }
}

/// 待辦的勾選框：閱讀時點一下就能勾，馬上更新、背景送到 Notion
private struct TodoMarker: View {
    let checked: Bool
    let blockID: String
    let toggle: ((String) -> Void)?

    var body: some View {
        let image = Image(systemName: checked ? "checkmark.square.fill" : "square")
            .foregroundStyle(checked ? Color.accentColor : Color.secondary)
        if let toggle {
            Button { toggle(blockID) } label: { image.contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityLabel(checked ? "標成未完成" : "標成完成")
                .appFeedback(.selection, trigger: checked)
        } else {
            image
        }
    }
}

/// 文字（含格式、連結）
struct RichTextView: View {
    let text: RichText
    var color: String?
    var font: Font = Typography.body

    var body: some View {
        Text(text.attributed())
            .font(font)
            .lineSpacing(4)
            .foregroundStyle(color.flatMap { NotionColor.colors($0)?.0 } ?? .primary)
            .padding(.horizontal, NotionColor.background(color) == nil ? 0 : 4)
            .background(NotionColor.background(color) ?? .clear, in: .rect(cornerRadius: 4))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 清單項目：符號＋內容，對齊第一行
private struct ListItem<Marker: View, Content: View>: View {
    let marker: Marker
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            marker
                .font(Typography.body)
                .frame(minWidth: 16, alignment: .trailing)
            content()
        }
    }
}

/// 摺疊區塊：點標題展開，子區塊自然推開下方內容
private struct ToggleBlock: View {
    let title: RichText
    let children: [NoteBlock]
    let depth: Int
    let font: Font

    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.blockSpacing) {
            Button {
                withAnimation(Motion.expand(reduceMotion: reduceMotion)) { expanded.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 16)
                    Text(title.attributed())
                        .font(font)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "已展開" : "已收合")
            .appFeedback(.selection, trigger: expanded)

            if expanded {
                Group {
                    if children.isEmpty {
                        Text("沒有內容").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        BlockList(blocks: children, depth: depth + 1)
                    }
                }
                .padding(.leading, Metrics.indent + 2)
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
    }
}

private struct CodeBlockView: View {
    let code: String
    let language: String
    let caption: RichText

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(language.capitalized)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .accessibilityLabel("拷貝程式碼")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if !caption.isEmpty { Caption(text: caption) }
        }
        .padding(12)
        .background(.fill.quinary, in: .rect(cornerRadius: Metrics.smallCorner))
    }
}

struct Caption: View {
    let text: RichText
    var body: some View {
        Text(text.attributed())
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}

private struct AttachmentRow: View {
    let kind: String
    let source: FileSource
    let caption: RichText
    @Environment(\.openURL) private var openURL
    @State private var showsExpired = false

    private var icon: String {
        switch kind {
        case "pdf": "doc.richtext"
        case "video": "play.rectangle"
        case "audio": "waveform"
        default: "paperclip"
        }
    }

    private var name: String {
        if !caption.isEmpty { return caption.plain }
        if let name = source.name, !name.isEmpty { return name }
        return source.url?.lastPathComponent.removingPercentEncoding ?? "附件"
    }

    var body: some View {
        Button {
            if source.isExpired { showsExpired = true } else if let url = source.url { openURL(url) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 22)
                Text(name).lineLimit(1)
                Spacer()
                Image(systemName: "arrow.up.forward").font(.footnote).foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(.fill.quinary, in: .rect(cornerRadius: Metrics.smallCorner))
        }
        .buttonStyle(.plain)
        .alert("連結已過期", isPresented: $showsExpired) {
            Button("好", role: .cancel) {}
        } message: {
            Text("Notion 的檔案連結約一小時後失效。下拉重新整理頁面後再開一次。")
        }
    }
}

private struct BookmarkRow: View {
    let url: URL?
    let caption: RichText

    var body: some View {
        if let url {
            Link(destination: AppLink.rewrite(url)) {
                HStack(spacing: 10) {
                    Image(systemName: "link").foregroundStyle(.secondary).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(caption.isEmpty ? (url.host() ?? url.absoluteString) : caption.plain)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(.fill.quinary, in: .rect(cornerRadius: Metrics.smallCorner))
            }
        }
    }
}

private struct LinkedPageRow: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage).foregroundStyle(.secondary).frame(width: 22)
                Text(title).underline(color: .secondary.opacity(0.5))
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct LinkToPageRow: View {
    let pageID: String
    @Query private var pages: [PageRecord]
    @Environment(\.openRoute) private var openRoute

    init(pageID: String) {
        self.pageID = pageID
        let id = pageID
        _pages = Query(filter: #Predicate<PageRecord> { $0.notionID == id })
    }

    var body: some View {
        LinkedPageRow(title: pages.first?.displayTitle ?? "連結的頁面", systemImage: "arrow.turn.down.right") {
            if let page = pages.first { openRoute(.record(page)) } else { openRoute(.page(pageID)) }
        }
    }
}

/// 表格：可橫向捲動，第一列／第一欄可設為標題
private struct TableBlockView: View {
    let rows: [NoteBlock]
    let hasColumnHeader: Bool
    let hasRowHeader: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { rowIndex, row in
                    if case .tableRow(let cells) = row.content {
                        GridRow {
                            ForEach(Array(cells.enumerated()), id: \.offset) { column, cell in
                                let isHeader = (hasColumnHeader && rowIndex == 0) || (hasRowHeader && column == 0)
                                Text(cell.attributed())
                                    .font(isHeader ? .subheadline.weight(.semibold) : .subheadline)
                                    .textSelection(.enabled)
                                    .frame(minWidth: 80, maxWidth: 240, alignment: .leading)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(isHeader ? Color.secondary.opacity(0.08) : .clear)
                                    .overlay(alignment: .trailing) { Rectangle().fill(.separator).frame(width: 0.5) }
                            }
                        }
                        .overlay(alignment: .bottom) { Rectangle().fill(.separator).frame(height: 0.5) }
                    }
                }
            }
            .overlay { RoundedRectangle(cornerRadius: Metrics.smallCorner).strokeBorder(.separator, lineWidth: 0.5) }
            .clipShape(.rect(cornerRadius: Metrics.smallCorner))
        }
    }
}

/// 不支援的區塊：原樣保留，提示到 Notion 編輯，不轉換、不刪除
private struct UnsupportedBlockView: View {
    let type: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.dashed").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("這個區塊（\(type)）暫時不支援顯示")
                    .font(.subheadline)
                Text("內容已原樣保留，可以在 Notion 查看或編輯。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .overlay { RoundedRectangle(cornerRadius: Metrics.smallCorner).strokeBorder(.separator, style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
        .accessibilityElement(children: .combine)
    }
}
