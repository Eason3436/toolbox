import SwiftData
import SwiftUI

/// 頁首的小提示：這頁還有幾項修改沒送到 Notion。平常（都送完了）不顯示
struct PendingChangesBadge: View {
    let pageID: String
    let action: () -> Void

    @Environment(Outbox.self) private var outbox
    @Query(sort: \PendingOperation.createdAt) private var operations: [PendingOperation]

    private var mine: [PendingOperation] { operations.filter { $0.pageID == pageID } }

    var body: some View {
        let ops = mine
        if !ops.isEmpty {
            Button(action: action) {
                HStack(spacing: 6) {
                    if ops.contains(where: \.needsAttention) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text("有修改需要你確認")
                    } else if outbox.isSending {
                        ProgressView().controlSize(.mini)
                        Text("正在儲存到 Notion")
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text(outbox.waitingReason == nil ? "\(ops.count) 項修改待同步" : "離線中，\(ops.count) 項修改會在連線後送出")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .transition(.opacity)
        }
    }
}

/// 還沒送到 Notion 的修改。衝突、被拒絕的要在這裡決定怎麼處理
struct PendingChangesView: View {
    /// nil：全部頁面
    var pageID: String?

    @Environment(Outbox.self) private var outbox
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \PendingOperation.createdAt) private var operations: [PendingOperation]
    @State private var discarding: PendingOperation?

    private var shown: [PendingOperation] {
        guard let pageID else { return operations }
        return operations.filter { $0.pageID == pageID }
    }

    var body: some View {
        List {
            let attention = shown.filter(\.needsAttention)
            if !attention.isEmpty {
                Section {
                    ForEach(attention) { op in row(op) }
                } header: {
                    Text("需要你確認")
                } footer: {
                    Text("同一頁後面的修改會等這幾項處理完再送出。")
                }
            }
            let waiting = shown.filter { !$0.needsAttention }
            if !waiting.isEmpty {
                Section {
                    ForEach(waiting) { op in row(op) }
                } header: {
                    Text("等待送出")
                } footer: {
                    if let reason = outbox.waitingReason { Text(reason) }
                }
            }
        }
        .overlay {
            if shown.isEmpty {
                ContentUnavailableView("修改都已同步", systemImage: "checkmark.icloud",
                                       description: Text("所有修改都已經存到 Notion。"))
            }
        }
        .navigationTitle("待同步的修改")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
            ToolbarItem(placement: .bottomBar) {
                Button {
                    outbox.flush()
                } label: {
                    Label("立即送出", systemImage: "arrow.up.circle")
                }
                .disabled(outbox.isSending || shown.allSatisfy(\.needsAttention))
            }
        }
        .confirmationDialog("捨棄這項修改？", isPresented: Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } }),
                            titleVisibility: .visible, presenting: discarding) { op in
            Button("捨棄修改", role: .destructive) { outbox.discard(op) }
        } message: { _ in
            Text("這台 iPhone 上會還原成修改前的樣子，這項修改不會送到 Notion，也無法復原。")
        }
    }

    @ViewBuilder
    private func row(_ op: PendingOperation) -> some View {
        if op.state == .conflict {
            NavigationLink {
                ConflictView(operation: op)
            } label: {
                OperationRow(operation: op, pageTitle: title(of: op))
            }
        } else {
            OperationRow(operation: op, pageTitle: title(of: op))
                .swipeActions {
                    Button("捨棄", role: .destructive) { discarding = op }
                    if op.state == .failed {
                        Button("重試") { outbox.retry(op) }.tint(.accentColor)
                    }
                }
                .contextMenu {
                    if op.state == .failed {
                        Button { outbox.retry(op) } label: { Label("重試", systemImage: "arrow.clockwise") }
                    }
                    Button(role: .destructive) { discarding = op } label: { Label("捨棄修改", systemImage: "trash") }
                }
        }
    }

    private func title(of op: PendingOperation) -> String? {
        guard pageID == nil else { return nil }
        let id = op.pageID
        var descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.notionID == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor).first)?.displayTitle
    }
}

private struct OperationRow: View {
    let operation: PendingOperation
    let pageTitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(operation.summary).lineLimit(2)
            HStack(spacing: 6) {
                if let pageTitle { Text(pageTitle).lineLimit(1) }
                Text(status)
            }
            .font(.caption)
            .foregroundStyle(operation.needsAttention ? Color.orange : Color.secondary)
            if let error = operation.lastError, operation.state == .failed {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var status: String {
        switch operation.state {
        case .pending: operation.createdAt.formatted(.relative(presentation: .named))
        case .uncertain: "確認中：上次沒收到 Notion 的回應"
        case .conflict: "Notion 上也被改過"
        case .failed: "Notion 沒有接受"
        }
    }
}

/// 衝突：同一個區塊在這段時間也在 Notion 被改過。並排顯示兩個版本，讓使用者選
struct ConflictView: View {
    let operation: PendingOperation

    @Environment(Outbox.self) private var outbox
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    private var remoteText: String {
        operation.remote.map { BlockWrite.richText($0).plain } ?? ""
    }

    private var mineText: String {
        let id = operation.targetID
        var descriptor = FetchDescriptor<BlockRecord>(predicate: #Predicate { $0.blockID == id })
        descriptor.fetchLimit = 1
        if let record = try? context.fetch(descriptor).first, let raw = JSONValue.decode(record.raw) {
            return BlockWrite.richText(raw).plain
        }
        return ""
    }

    var body: some View {
        List {
            Section {
                version(mineText)
            } header: {
                Text("這台 iPhone 上的版本")
            }
            Section {
                version(remoteText)
            } header: {
                Text("Notion 上的版本")
            } footer: {
                if let date = NotionDate.parse(operation.remote?["last_edited_time"]?.string) {
                    Text("Notion 上的版本在 \(date.formatted(.relative(presentation: .named)))修改。")
                }
            }
            Section {
                Button("保留我的版本") {
                    outbox.keepMine(operation)
                    dismiss()
                }
                Button("改用 Notion 的版本") {
                    outbox.useRemote(operation)
                    dismiss()
                }
                Button("兩個都保留") {
                    outbox.keepBoth(operation)
                    dismiss()
                }
            } footer: {
                Text("「兩個都保留」會把我的版本放在 Notion 版本下面一個新區塊。")
            }
        }
        .navigationTitle("兩邊都改過")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func version(_ text: String) -> some View {
        Text(text.isEmpty ? "（空白）" : text)
            .foregroundStyle(text.isEmpty ? .secondary : .primary)
            .textSelection(.enabled)
            .padding(.vertical, 4)
    }
}
