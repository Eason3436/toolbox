import SwiftUI

/// 字元矩陣 → 交易列。播完呼叫 `onFinished` 換成匯入預覽
struct RowAssemblyView: View {
    let assets: DocumentScanAssets
    let rows: [ImportRow]
    var onFinished: () -> Void

    @Environment(\.displayScale) private var displayScale
    @State private var startedAt = Date.now
    @State private var size: CGSize = .zero
    @State private var assembly: RowAssembly?

    var body: some View {
        TimelineView(.animation(paused: assembly == nil)) { timeline in
            let time = timeline.date.timeIntervalSince(startedAt)
            ZStack {
                if let assembly {
                    Canvas { context, _ in draw(assembly, at: time, in: &context) }
                    VStack(spacing: 0) {
                        ForEach(rows.prefix(assembly.rowCount).enumerated(), id: \.element.id) { index, row in
                            ImportRowSummary(row: row)
                                .frame(height: RowAssembly.rowHeight)
                                .opacity(assembly.rowOpacity(row: index, at: time))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: assembly.map { time >= $0.duration } ?? false) { _, isDone in
                if isDone { onFinished() }
            }
        }
        .padding(.horizontal, 24)
        .onGeometryChange(for: CGSize.self) { proxy in
            CGSize(width: proxy.size.width - 48, height: proxy.size.height)
        } action: { newSize in
            guard assembly == nil, newSize.width > 0 else { return }
            size = newSize
            assembly = RowAssembly(matrix: assets.cells, layout: assets.layout, origin: matrixRect.origin, size: newSize, rowCount: rows.count)
            startedAt = .now
        }
        .accessibilityHidden(true)
    }

    private var matrixRect: CGRect {
        let document = assets.layout.documentSize
        return CGRect(x: (size.width - document.width) / 2, y: (size.height - document.height) / 2,
                      width: document.width, height: document.height)
    }

    private func draw(_ assembly: RowAssembly, at time: Double, in context: inout GraphicsContext) {
        var background = context
        background.opacity = assembly.matrixOpacity(at: time)
        background.draw(Image(decorative: assets.matrix, scale: displayScale), in: matrixRect)

        let font = Font.system(size: assets.layout.fontSize, weight: .medium, design: .monospaced)
        let glyphs = CharacterMatrix.glyphs.map { context.resolve(Text(String($0)).font(font)) }
        for mover in assembly.movers {
            var glyph = glyphs[mover.glyph]
            glyph.shading = .color(.primary.opacity(0.75 * assembly.glyphOpacity(row: mover.row, at: time)))
            context.draw(glyph, at: assembly.position(of: mover, at: time))
        }
    }
}

/// 一列交易的摘要：完成動畫和匯入預覽共用，換過去時長得一樣
struct ImportRowSummary: View {
    let row: ImportRow
    var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).lineLimit(1)
                Text(detail ?? row.date.map { DateText.localized($0, "yMMMd") } ?? "沒有日期")
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Text(amountText)
                .monospacedDigit()
                .foregroundStyle(row.kind == .income ? Color.green : Color.primary)
        }
    }

    private var amountText: String {
        guard let amount = row.amount else { return "沒有金額" }
        return (row.kind == .income ? "+" : "") + Money.format(amount)
    }
}
