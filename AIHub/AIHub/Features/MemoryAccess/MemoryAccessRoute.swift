import SwiftUI
import HubKit

/// 記憶庫與權限的畫面（設定分頁、記憶分頁共用）。
enum MemoryAccessRoute: Hashable {
    /// 記憶庫清單。
    case libraries
    /// 一個 Agent 對每個記憶庫的權限。
    case agent(String)
    /// 一個記憶庫有哪些 Agent 能存取。
    case library(String)
    /// 啟用限制前的檢查。
    case activation
    case audit
}

extension View {
    func memoryAccessDestinations() -> some View {
        navigationDestination(for: MemoryAccessRoute.self) { route in
            MemoryAccessDestination(route: route)
        }
    }
}

/// 共用的讀取中、錯誤、伺服器尚未支援狀態；讀到資料才顯示各畫面。
private struct MemoryAccessDestination: View {
    let route: MemoryAccessRoute
    @Environment(MemoryAccessStore.self) private var access

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.hubBackground)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .task { await access.refresh() }
    }

    private var title: String {
        switch route {
        case .libraries: return "記憶庫與權限"
        case .agent(let id): return AgentIdentity(id).displayName
        case .library(let id): return access.library(id)?.name ?? "記憶庫"
        case .activation: return "檢查並啟用"
        case .audit: return "權限異動紀錄"
        }
    }

    @ViewBuilder
    private var content: some View {
        if let state = access.state.value {
            screen(state)
                .refreshable { await access.refresh() }
        } else if access.isUnsupported {
            ContentUnavailableView {
                Label("伺服器尚未支援記憶庫", systemImage: "server.rack")
            } description: {
                Text("AI Hub 後端更新之前，不能分類記憶或設定各個 AI 的記憶庫權限。各個 AI 目前的存取範圍沒有改變。")
            } actions: {
                Button("重新檢查", systemImage: "arrow.clockwise") {
                    Task { await access.refresh() }
                }
                .disabled(access.state.isLoading)
            }
            .accessibilityIdentifier("memoryAccessUnsupported")
        } else if let error = access.state.error {
            HubErrorState(error: error) { await access.refresh() }
        } else {
            HubLoadingPlaceholder(text: "正在讀取記憶庫權限")
        }
    }

    @ViewBuilder
    private func screen(_ state: MemoryAccessState) -> some View {
        switch route {
        case .libraries: MemoryLibrariesView(state: state)
        case .agent(let id): MemoryAccessEditorView(state: state, axis: .agent(id))
        case .library(let id): MemoryAccessEditorView(state: state, axis: .library(id))
        case .activation: MemoryAccessActivationView(state: state)
        case .audit: MemoryAccessAuditView(state: state)
        }
    }
}
