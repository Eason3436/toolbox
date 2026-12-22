import SwiftUI
import HubKit

/// 記憶庫清單：是否已啟用限制、每個記憶庫的筆數與可存取的 AI 數、新增自訂記憶庫。
struct MemoryLibrariesView: View {
    let state: MemoryAccessState
    @Environment(MemoryAccessStore.self) private var access
    @State private var isAdding = false
    @State private var newName = ""
    /// 同一次新增固定用同一個 key：結果不確定時再按一次不會建立兩個。
    @State private var requestKey = UUID().uuidString
    @State private var notice: HubNotice?

    var body: some View {
        List {
            MemoryAccessStatusSection(isEnforced: state.isEnforced)
            Section {
                ForEach(state.libraries) { library in
                    NavigationLink(value: MemoryAccessRoute.library(library.id)) {
                        MemoryLibraryRow(library: library, readerCount: readerCount(library.id))
                    }
                    .accessibilityIdentifier("memoryLibraryRow-\(library.id)")
                }
            } header: {
                Text("記憶庫")
            } footer: {
                Text("還沒整理的記憶都在「未分類」。新的記憶庫一開始所有 AI 都是「拒絕」。")
            }
            Section("AI") {
                ForEach(state.agents) { agent in
                    NavigationLink(value: MemoryAccessRoute.agent(agent.id)) {
                        HubAgentLabel(agent.id, showsClient: true)
                    }
                    .accessibilityIdentifier("memoryAccessAgent-\(agent.id)")
                }
            }
            Section {
                NavigationLink(value: MemoryAccessRoute.audit) {
                    Label("權限異動紀錄", systemImage: "clock.arrow.circlepath")
                }
                .accessibilityIdentifier("memoryAccessAuditLink")
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("新增記憶庫", systemImage: "plus") { isAdding = true }
                    .disabled(access.isWriting)
                    .accessibilityIdentifier("addMemoryLibraryButton")
            }
        }
        .alert("新增記憶庫", isPresented: $isAdding) {
            TextField("名稱", text: $newName)
            Button("新增", action: add)
                .disabled(MemoryLibrary.nameIssue(newName, existing: state.libraries) != nil)
            Button("取消", role: .cancel) {}
        } message: {
            Text("名稱不能重複。建立後所有 AI 都是「拒絕」，要自己開放。")
        }
        .hubNotice($notice)
        .accessibilityIdentifier("memoryLibraries")
    }

    private func readerCount(_ libraryID: String) -> Int {
        state.agents.count { $0.effective($0.granted(libraryID)) > .deny }
    }

    private func add() {
        let name = newName
        Task {
            let outcome = await access.create(MemoryLibraryCreate(requestKey: requestKey, name: name))
            if case .saved = outcome {
                newName = ""
                requestKey = UUID().uuidString
            }
            notice = .from(outcome, success: "已新增記憶庫", successMessage: "所有 AI 目前都是「拒絕」。", subject: "記憶庫")
        }
    }
}

private struct MemoryLibraryRow: View {
    let library: MemoryLibrary
    let readerCount: Int

    var body: some View {
        LabeledContent {
            if let count = library.count {
                Text(count.formatted())
                    .monospacedDigit()
                    .accessibilityLabel("\(count.formatted()) 筆")
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(library.name)
                    Text(readerCount == 0 ? "沒有開放給 AI" : "開放給 \(readerCount.formatted()) 個 AI")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: library.systemImage)
            }
        }
    }
}

/// 限制有沒有在伺服器上生效。沒啟用時一定要說清楚，不能讓人以為已經受保護。
struct MemoryAccessStatusSection: View {
    let isEnforced: Bool

    var body: some View {
        Section {
            if isEnforced {
                Label("已啟用權限限制", systemImage: "checkmark.shield")
                    .accessibilityIdentifier("memoryAccessEnforced")
            } else {
                Label("尚未啟用權限限制", systemImage: "exclamationmark.shield")
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("memoryAccessNotEnforced")
                NavigationLink("檢查並啟用", value: MemoryAccessRoute.activation)
                    .accessibilityIdentifier("memoryAccessActivationLink")
            }
        } footer: {
            Text(isEnforced
                 ? "伺服器會檢查每一次存取，變更後的下一個請求就生效，不用重新連線。"
                 : "下面的設定還沒有生效，各個 AI 仍照原本的授權存取記憶。設定好之後再啟用。")
        }
    }
}
