import SwiftUI
import UIKit

/// 編輯模式的正文：一列一個區塊。文字類區塊可以直接改；其他區塊原樣顯示、不能改
struct EditorView: View {
    @Bindable var store: EditorStore

    var body: some View {
        ScrollViewReader { proxy in
            LazyVStack(alignment: .leading, spacing: Metrics.blockSpacing) {
                ForEach(store.rows) { row in
                    EditorRowView(row: row, store: store,
                                  focusToken: store.focus?.row == row.id ? store.focus?.token : nil,
                                  isOnlyRow: store.rows.count == 1)
                        .id(row.id)
                }
                Button {
                    store.appendParagraph()
                } label: {
                    Label(store.rows.isEmpty ? "開始輸入" : "新增段落", systemImage: "plus")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .onChange(of: store.focus) { _, request in
                guard let request else { return }
                withAnimation(Motion.snappy) { proxy.scrollTo(request.row, anchor: .center) }
            }
        }
    }
}

private struct EditorRowView: View {
    let row: EditorStore.Row
    let store: EditorStore
    let focusToken: UUID?
    let isOnlyRow: Bool

    private var style: EditorStyle { EditorStyle(type: row.type, checked: row.checked) }

    var body: some View {
        Group {
            if let locked = row.locked {
                BlockView(block: locked, depth: row.depth)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(4)
                            .accessibilityLabel("這個區塊不能在 App 裡編輯")
                    }
            } else {
                editable
            }
        }
        .padding(.leading, CGFloat(row.depth) * Metrics.indent)
    }

    private var editable: some View {
        HStack(alignment: .top, spacing: 8) {
            marker
            BlockTextView(row: row, store: store, focusToken: focusToken,
                          placeholder: isOnlyRow || row.type != "paragraph" ? BlockWrite.label(row.type) : nil)
        }
        .padding(.top, topPadding)
        .padding(.vertical, row.type == "callout" ? 10 : 0)
        .padding(.horizontal, row.type == "callout" ? 12 : 0)
        .background {
            if row.type == "callout" {
                RoundedRectangle(cornerRadius: Metrics.smallCorner).fill(Color.secondary.opacity(0.08))
            }
        }
        .overlay(alignment: .leading) {
            if row.type == "quote" {
                RoundedRectangle(cornerRadius: 1.5).fill(.primary.opacity(0.7)).frame(width: 3)
            }
        }
        .padding(.leading, row.type == "quote" ? 15 : 0)
    }

    private var topPadding: CGFloat {
        switch row.type {
        case "heading_1": 16
        case "heading_2", "heading_3", "heading_4": 10
        default: 0
        }
    }

    @ViewBuilder
    private var marker: some View {
        let height = style.font.lineHeight
        switch row.type {
        case "bulleted_list_item":
            Text(row.depth % 2 == 0 ? "•" : "◦").fontWeight(.bold)
                .frame(minWidth: 16, minHeight: height, alignment: .trailing)
        case "numbered_list_item":
            Text("\(row.number).").monospacedDigit()
                .frame(minWidth: 16, minHeight: height, alignment: .trailing)
        case "to_do":
            Button {
                store.toggleChecked(row.id)
            } label: {
                Image(systemName: row.checked ? "checkmark.square.fill" : "square")
                    .foregroundStyle(row.checked ? Color.accentColor : Color.secondary)
                    .frame(minWidth: 16, minHeight: height)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.checked ? "標成未完成" : "標成完成")
            .appFeedback(.selection, trigger: row.checked)
        case "toggle":
            Image(systemName: "chevron.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: height)
        case "callout":
            Text(row.locked == nil ? "💡" : "").frame(minHeight: height)
        default:
            EmptyView()
        }
    }
}

/// 編輯時貼在鍵盤上方的工具列：轉換類型、刪除區塊、收鍵盤
struct EditorToolbar: View {
    let store: EditorStore

    var body: some View {
        HStack(spacing: 4) {
            Menu {
                ForEach(BlockWrite.creatableTypes, id: \.self) { type in
                    Button {
                        if let row = store.focusedRow { store.turnInto(row, type: type) }
                    } label: {
                        Label(BlockWrite.label(type), systemImage: BlockWrite.symbol(type))
                    }
                }
            } label: {
                Label("轉換成", systemImage: "textformat")
                    .padding(.horizontal, 12)
                    .frame(height: 40)
            }
            .disabled(!store.canTurnInto(store.focusedRow))

            Button {
                if let row = store.focusedRow { store.delete(row) }
            } label: {
                Image(systemName: "trash")
                    .frame(width: 44, height: 40)
            }
            .disabled(store.focusedRow == nil)
            .accessibilityLabel("刪除這個區塊")

            Spacer(minLength: 0)

            Button {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            } label: {
                Image(systemName: "keyboard.chevron.compact.down")
                    .frame(width: 44, height: 40)
            }
            .accessibilityLabel("收起鍵盤")
        }
        .labelStyle(.titleAndIcon)
        .font(.subheadline.weight(.medium))
        .tint(.primary)
        .padding(.horizontal, 6)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.bottom, 6)
    }
}

/// 刪除後的復原提示，幾秒後自己消失
struct UndoDeleteBanner: View {
    let store: EditorStore

    var body: some View {
        if let deleted = store.lastDeleted {
            HStack(spacing: 12) {
                Text(deleted.preview.isEmpty ? "已刪除區塊" : "已刪除「\(deleted.preview.prefix(12))」")
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button("復原") { store.undoDelete() }
                    .fontWeight(.semibold)
            }
            .font(.subheadline)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, Metrics.pagePadding)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: deleted.blockID) {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { withAnimation(Motion.fade) { store.dismissUndo() } }
            }
        }
    }
}
