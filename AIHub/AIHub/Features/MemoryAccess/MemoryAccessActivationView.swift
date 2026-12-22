import SwiftUI
import HubKit

/// 啟用前的檢查：列出每個 AI 的初始權限，以及啟用後會少掉多少記憶。由使用者確認後才開始限制。
struct MemoryAccessActivationView: View {
    let state: MemoryAccessState
    @Environment(MemoryAccessStore.self) private var access
    @State private var isConfirming = false
    @State private var notice: HubNotice?

    var body: some View {
        List {
            Section {
                Text(state.isEnforced
                     ? "權限限制已經啟用，下面是目前的權限。"
                     : "啟用後，伺服器會照下面的權限限制每個 AI。沒有設定的記憶庫一律拒絕，記憶的內容與分享範圍都不會改變。")
            }
            ForEach(state.agents) { agent in
                Section {
                    ForEach(state.libraries) { library in
                        let level = agent.granted(library.id)
                        LabeledContent {
                            Label(agent.effective(level).label, systemImage: agent.effective(level).systemImage)
                                .foregroundStyle(level == .deny ? .secondary : .primary)
                        } label: {
                            Text(library.name)
                        }
                    }
                    if let impact = agent.impact {
                        MemoryAccessImpactRow(impact: impact)
                    }
                } header: {
                    HubAgentLabel(agent.id, showsClient: true)
                }
            }
            if !state.isEnforced {
                Section {
                    Button("啟用權限限制", systemImage: "checkmark.shield") { isConfirming = true }
                        .disabled(access.isWriting || state.unownedCount > 0)
                        .accessibilityIdentifier("activateMemoryAccessButton")
                        .confirmationDialog("啟用權限限制？", isPresented: $isConfirming, titleVisibility: .visible) {
                            Button("啟用", action: activate)
                                .accessibilityIdentifier("confirmActivateMemoryAccess")
                            Button("取消", role: .cancel) {}
                        } message: {
                            Text(confirmation)
                        }
                } footer: {
                    if state.unownedCount > 0 {
                        Text("還不能啟用：伺服器上有 \(state.unownedCount.formatted()) 筆記憶沒有擁有者，無法套用權限。要先由後端確認歸屬。")
                    } else {
                        Text("啟用後可以隨時調整各項權限，但不能在 App 裡整個關閉。")
                    }
                }
            }
        }
        .hubNotice($notice)
        .accessibilityIdentifier("memoryAccessActivation")
    }

    private var confirmation: String {
        let affected = state.agents.count { $0.impact?.losesAccess == true }
        return affected == 0
            ? "所有 AI 的下一個請求就會照這份權限檢查。"
            : "有 \(affected.formatted()) 個 AI 會讀不到或改不了一部分記憶，下一個請求就生效。"
    }

    private func activate() {
        Task {
            let outcome = await access.activate(expectedRevision: state.revision)
            notice = .from(outcome, success: "已啟用權限限制", successMessage: "伺服器會檢查每一次記憶存取。", subject: "權限")
        }
    }
}

private struct MemoryAccessImpactRow: View {
    let impact: MemoryAccessImpact

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("可讀取：\(impact.readableNow.formatted()) → \(impact.readableAfter.formatted()) 筆")
            Text("可修改：\(impact.writableNow.formatted()) → \(impact.writableAfter.formatted()) 筆")
        }
        .font(.footnote)
        .monospacedDigit()
        .foregroundStyle(impact.losesAccess ? Color.orange : Color.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "可讀取從 \(impact.readableNow.formatted()) 筆變成 \(impact.readableAfter.formatted()) 筆，"
                + "可修改從 \(impact.writableNow.formatted()) 筆變成 \(impact.writableAfter.formatted()) 筆"
        )
    }
}
