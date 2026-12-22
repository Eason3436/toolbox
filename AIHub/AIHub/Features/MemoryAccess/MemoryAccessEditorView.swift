import SwiftUI
import HubKit

/// 權限編輯：從 AI 看每個記憶庫，或從記憶庫看每個 AI。兩個方向改的是同一份矩陣。
/// 儲存前列出變更；送出時帶矩陣版本，409 不覆蓋、重新載入。
struct MemoryAccessEditorView: View {
    enum Axis: Hashable {
        case agent(String)
        case library(String)
    }

    let state: MemoryAccessState
    let axis: Axis
    @Environment(MemoryAccessStore.self) private var access
    @State private var draft: MemoryAccessDraft
    @State private var isConfirming = false
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var notice: HubNotice?

    init(state: MemoryAccessState, axis: Axis) {
        self.state = state
        self.axis = axis
        _draft = State(initialValue: MemoryAccessDraft(base: state))
    }

    var body: some View {
        List {
            MemoryAccessStatusSection(isEnforced: state.isEnforced)
            Section {
                rows
            } header: {
                Text(header)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(MemoryAccessLevel.allCases, id: \.self) { level in
                        Text("\(level.label)：\(level.explanation)")
                    }
                    Text("記憶庫權限只會縮小 AI 原本的授權，不會放寬。")
                }
            }
        }
        .toolbar {
            if let library, library.isRenamable {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重新命名", systemImage: "pencil", action: startRenaming)
                        .disabled(access.isWriting)
                        .accessibilityIdentifier("renameMemoryLibraryButton")
                }
            }
        }
        // 識別碼要放在底部操作列之前，放在後面會蓋掉操作列按鈕自己的識別碼。
        .accessibilityIdentifier("memoryAccessEditor")
        .safeAreaBar(edge: .bottom) {
            if draft.hasChanges {
                MemoryAccessSaveBar(
                    changeCount: draft.changes.count,
                    isOutdated: draft.base.revision != state.revision,
                    isSaving: access.isWriting,
                    discard: { draft = MemoryAccessDraft(base: state) },
                    save: { isConfirming = true }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .hubAnimation(value: draft.hasChanges)
        .onChange(of: state) { _, newValue in
            // 沒改東西就跟著伺服器；有改的話保留，送出時版本不符會被擋下。
            if !draft.hasChanges { draft = MemoryAccessDraft(base: newValue) }
        }
        .alert("套用這些權限變更？", isPresented: $isConfirming) {
            Button("套用", action: save)
                .accessibilityIdentifier("confirmMemoryAccess")
            Button("取消", role: .cancel) {}
        } message: {
            Text(confirmation)
        }
        .alert("重新命名記憶庫", isPresented: $isRenaming) {
            TextField("名稱", text: $newName)
            Button("儲存", action: rename)
                .disabled(MemoryLibrary.nameIssue(newName, existing: state.libraries, excluding: library?.id) != nil)
            Button("取消", role: .cancel) {}
        }
        .hubNotice($notice)
    }

    private var library: MemoryLibrary? {
        if case .library(let id) = axis { return state.library(id: id) }
        return nil
    }

    private var header: String {
        switch axis {
        case .agent: return "各記憶庫的權限"
        case .library: return "各個 AI 的權限"
        }
    }

    @ViewBuilder
    private var rows: some View {
        switch axis {
        case .agent(let id):
            if let agent = state.agent(id: id) {
                ForEach(state.libraries) { library in
                    MemoryAccessPicker(agent: agent, level: $draft[.init(agentID: id, libraryID: library.id)]) {
                        Label(library.name, systemImage: library.systemImage)
                    }
                    .accessibilityIdentifier("accessPicker-\(library.id)")
                }
            } else {
                Text("伺服器沒有回傳這個 AI 的記憶庫權限，所以是「拒絕」。")
                    .foregroundStyle(.secondary)
            }
        case .library(let id):
            ForEach(state.agents) { agent in
                MemoryAccessPicker(agent: agent, level: $draft[.init(agentID: agent.id, libraryID: id)]) {
                    HubAgentLabel(agent.id, showsClient: true)
                }
                .accessibilityIdentifier("accessPicker-\(agent.id)")
            }
        }
    }

    private var confirmation: String {
        let lines = draft.changes.map { change in
            let agent = AgentIdentity(change.agentID).detailedName
            let library = state.library(id: change.libraryID)?.name ?? change.libraryID
            let line = "• \(agent)・\(library)：\(change.from.label) → \(change.to.label)（\(change.isWidening ? "新增權限" : "撤銷權限")）"
            guard let reason = state.agent(id: change.agentID)?.limitReason(for: change.to) else { return line }
            return line + "\n  " + reason
        }
        let effect = state.isEnforced
            ? "對之後的請求立即生效。AI 已經讀過的內容無法收回。"
            : "尚未啟用權限限制，這次只會先存成設定。"
        return (lines + ["", effect]).joined(separator: "\n")
    }

    private func save() {
        guard let update = draft.makeUpdate() else { return }
        Task {
            let outcome = await access.updateAccess(update)
            if outcome.needsReload, let latest = access.state.value {
                draft = MemoryAccessDraft(base: latest)
            }
            notice = .from(
                outcome,
                success: "已更新權限",
                successMessage: state.isEnforced ? "之後的請求會照新的權限檢查。" : "已存成設定，啟用權限限制後才會生效。",
                subject: "權限"
            )
        }
    }

    private func startRenaming() {
        newName = library?.name ?? ""
        isRenaming = true
    }

    private func rename() {
        guard let library, let revision = library.revision else { return }
        let request = MemoryLibraryRename(libraryID: library.id, name: newName, expectedRevision: revision)
        Task {
            let outcome = await access.rename(request)
            notice = .from(outcome, success: "已重新命名", successMessage: "記憶與權限都沒有改變。", subject: "記憶庫")
        }
    }
}

/// 一格權限。伺服器說不能管理的 AI 只顯示目前的權限。
private struct MemoryAccessPicker<Title: View>: View {
    let agent: MemoryAccessAgent
    @Binding var level: MemoryAccessLevel
    @ViewBuilder let title: Title

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if agent.manageable {
                Picker(selection: $level) {
                    ForEach(MemoryAccessLevel.allCases, id: \.self) { option in
                        Label(option.label, systemImage: option.systemImage).tag(option)
                    }
                } label: {
                    title
                }
                .pickerStyle(.menu)
            } else {
                LabeledContent {
                    Text(level.label)
                } label: {
                    title
                }
                Text("伺服器標示這個 AI 不能在 App 裡管理。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let reason = agent.limitReason(for: level) {
                Label(reason, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .sensoryFeedback(.selection, trigger: level)
    }
}

private struct MemoryAccessSaveBar: View {
    let changeCount: Int
    let isOutdated: Bool
    let isSaving: Bool
    let discard: () -> Void
    let save: () -> Void

    var body: some View {
        VStack(spacing: HubSpacing.xs) {
            if isOutdated {
                Text("伺服器上的權限剛剛更新過。請先放棄再重新調整，送出不會覆蓋。")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: HubSpacing.s) {
                Button("放棄", action: discard)
                    .buttonStyle(.glass)
                Button(action: save) {
                    Text(isSaving ? "正在送出" : "儲存 \(changeCount.formatted()) 項變更")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("saveMemoryAccessButton")
            }
            .controlSize(.large)
            .disabled(isSaving)
        }
        .padding(.horizontal, HubSpacing.m)
        .padding(.bottom, HubSpacing.xs)
    }
}
