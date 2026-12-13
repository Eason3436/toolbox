import SwiftUI
import HubKit

/// 記憶正文的 Markdown 顯示（原生 Text，不用 WebView）。
/// 區塊由 HubKit 拆，行內（粗體、斜體、程式碼、連結）交給系統的 AttributedString；
/// 連結只保留 http／https，其他（javascript:、file: 等）一律拿掉。圖片不載入，只顯示替代文字。
struct MarkdownView: View {
    private let blocks: [IndexedBlock]

    private struct IndexedBlock: Identifiable {
        let id: Int
        let block: MarkdownBlock
    }

    init(_ source: String) {
        blocks = MarkdownParser.blocks(from: source).enumerated().map { IndexedBlock(id: $0.offset, block: $0.element) }
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: HubSpacing.s) {
            ForEach(blocks) { item in
                MarkdownBlockView(block: item.block)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 行內 Markdown → AttributedString，只保留安全的連結。
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        var result = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        let unsafe = result.runs.compactMap { run -> Range<AttributedString.Index>? in
            guard let link = run.link else { return nil }
            let scheme = link.scheme?.lowercased()
            return scheme == "http" || scheme == "https" ? nil : run.range
        }
        for range in unsafe {
            result[range].link = nil
        }
        return result
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(MarkdownView.inline(text))
                .font(headingFont(level))
                .padding(.top, level <= 2 ? HubSpacing.xs : HubSpacing.xxs)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
        case .paragraph(let text):
            Text(MarkdownView.inline(text))
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    listRow(marker: item.checked.map { $0 ? "checkmark.square.fill" : "square" }, text: item.text, prefix: "•", depth: item.depth)
                }
            }
        case .numberedList(let start, let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    listRow(marker: item.checked.map { $0 ? "checkmark.square.fill" : "square" }, text: item.text, prefix: "\(start + index).", depth: item.depth)
                }
            }
        case .quote(let text):
            HStack(alignment: .top, spacing: HubSpacing.s) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.secondary.opacity(0.4))
                    .frame(width: 3)
                    .accessibilityHidden(true)
                Text(MarkdownView.inline(text))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("引言：\(MarkdownText.inline(text))")
        case .code(_, let text):
            ScrollView(.horizontal) {
                Text(text)
                    .font(.callout.monospaced())
                    .padding(HubSpacing.s)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.hubInset, in: RoundedRectangle(cornerRadius: HubRadius.inner, style: .continuous))
        case .table(let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: HubSpacing.s, verticalSpacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(MarkdownView.inline(cell))
                                    .font(index == 0 ? .subheadline.weight(.semibold) : .subheadline)
                            }
                        }
                        if index == 0 {
                            Divider().gridCellUnsizedAxes(.horizontal)
                        }
                    }
                }
                .padding(HubSpacing.s)
            }
            .scrollIndicators(.hidden)
            .background(Color.hubInset, in: RoundedRectangle(cornerRadius: HubRadius.inner, style: .continuous))
        case .rule:
            Divider()
                .padding(.vertical, HubSpacing.xxs)
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title2.weight(.bold)
        case 2: return .title3.weight(.semibold)
        case 3: return .headline
        default: return .subheadline.weight(.semibold)
        }
    }

    private func listRow(marker: String?, text: String, prefix: String, depth: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: HubSpacing.xs) {
            if let marker {
                Image(systemName: marker)
                    .foregroundStyle(marker == "square" ? Color.secondary : Color.green)
                    .accessibilityLabel(marker == "square" ? "未完成" : "已完成")
            } else {
                Text(prefix)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Text(MarkdownView.inline(text))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.body)
        .padding(.leading, CGFloat(min(depth, 4)) * HubSpacing.m)
    }
}

/// 標籤之類的小東西：一行放不下就換行。
struct HubFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + CGFloat(max(rows.count - 1, 0)) * spacing
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
