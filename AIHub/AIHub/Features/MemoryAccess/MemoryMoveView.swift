import SwiftUI
import HubKit

/// 要移動的一批記憶（單筆或批次）。
struct MemoryMoveTarget: Identifiable {
    let id = UUID()
    let items: [MemoryMoveRequest.Item]

    /// 伺服器沒說在哪個記憶庫的不能移動（沒有基準可以擋衝突）。
    init?(_ memories: [MemoryRecord]) {
        items = memories.compactMap { memory in
            memory.libraryID.map { MemoryMoveRequest.Item(memoryID: memory.id, expectedLibraryID: $0) }
        }
        if items.isEmpty { return nil }
    }
}

/// 選目的記憶庫。移動會改變哪些 AI 能存取，所以確認前先列出來。
struct MemoryMoveView: View {
    let target: MemoryMoveTarget
    /// 送出後呼叫，由原本的畫面顯示結果。
    let onFinish: (HubWriteOutcome) -> Void

    @Environment(MemoryAccessStore.self) private var access
    @Environment(\.dismiss) private var dismiss
    @State private var libraryID: String?

    private var sources: Set<String> { Set(target.items.map(\.expectedLibraryID)) }

    private var request: MemoryMoveRequest? {
        guard let libraryID, let state = access.state.value else { return nil }
        let request = MemoryMoveRequest(items: target.items, libraryID: libraryID, expectedAccessRevision: state.revision)
        return request.validationIssue() == nil ? request : nil
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("目的記憶庫", selection: $libraryID) {
                        ForEach(access.libraries) { library in
                            // 全部都已經在這個記憶庫就不用移。
                            if sources != [library.id] {
                                Label(library.name, systemImage: library.systemImage).tag(String?.some(library.id))
                            }
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("移動 \(target.items.count.formatted()) 筆到")
                } footer: {
                    if target.items.count > MemoryMoveRequest.maxItems {
                        Text("一次最多移動 \(MemoryMoveRequest.maxItems) 筆，請減少選取。")
                    } else {
                        Text("只改分類。內容、版本、關聯和分享範圍都不變。")
                    }
                }
                if let libraryID, let state = access.state.value {
                    MemoryMoveEffectsSection(state: state, sources: sources, target: libraryID)
                }
            }
            .navigationTitle("移動記憶")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(access.isWriting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("移動", action: move)
                        .disabled(request == nil || access.isWriting)
                        .accessibilityIdentifier("confirmMoveButton")
                }
            }
            .interactiveDismissDisabled(access.isWriting)
        }
        .presentationDetents([.medium, .large])
    }

    private func move() {
        guard let request else { return }
        Task {
            let outcome = await access.move(request)
            onFinish(outcome)
            dismiss()
        }
    }
}

private struct MemoryMoveEffectsSection: View {
    let state: MemoryAccessState
    let sources: Set<String>
    let target: String

    var body: some View {
        let effects = state.moveEffects(from: sources, to: target)
        Section {
            if effects.isEmpty {
                Text("能存取的 AI 不變。")
                    .foregroundStyle(.secondary)
            }
            ForEach(effects) { effect in
                LabeledContent {
                    Label("\(effect.from.label) → \(effect.to.label)", systemImage: effect.isWidening ? "plus.circle" : "minus.circle")
                        .foregroundStyle(effect.isWidening ? .orange : .secondary)
                        .accessibilityLabel("\(effect.isWidening ? "新增權限" : "撤銷權限")，從\(effect.from.label)變成\(effect.to.label)")
                } label: {
                    HubAgentLabel(effect.agentID, showsClient: true)
                    if sources.count > 1 {
                        Text("原本在「\(state.library(id: effect.libraryID)?.name ?? "未知記憶庫")」")
                    }
                }
            }
        } header: {
            Text("AI 權限的改變")
        } footer: {
            Text(state.isEnforced ? "實際範圍仍受分享範圍等其他授權限制。" : "尚未啟用權限限制，啟用後才會照這樣檢查。")
        }
        .accessibilityIdentifier("moveEffects")
    }
}
