import SwiftUI

enum AppTab: Hashable {
    case home, workspace, settings, search
}

struct RootView: View {
    @Environment(SyncEngine.self) private var sync
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .home
    @State private var searchText = ""

    var body: some View {
        TabView(selection: $tab) {
            Tab("首頁", systemImage: "house", value: .home) {
                TabStack { HomeView(openSearch: { tab = .search }) }
            }
            Tab("工作區", systemImage: "square.stack", value: .workspace) {
                TabStack { WorkspaceView() }
            }
            Tab("設定", systemImage: "gearshape", value: .settings) {
                TabStack { SettingsView() }
            }
            Tab(value: .search, role: .search) {
                TabStack { SearchView(query: $searchText) }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { sync.syncIfNeeded() }
        }
    }
}
