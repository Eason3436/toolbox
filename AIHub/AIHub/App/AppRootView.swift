import SwiftUI
import HubKit

/// 依登入狀態切換：還原中 → 登入頁 → 五個分頁。
struct AppRootView: View {
    @Environment(SessionStore.self) private var session
    @Environment(ConnectivityMonitor.self) private var connectivity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var rootScenePhase

    var body: some View {
        Group {
            switch session.phase {
            case .restoring:
                LaunchView()
            case .signedOut(let reason):
                LoginView(reason: reason)
                    .transition(.opacity)
            case .signedIn(let account):
                MainTabView()
                    // 換帳號一定是全新的畫面樹，不留上一個帳號的狀態。
                    .id(account.userID)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: session.phase)
        .privacyShielded()
        .task {
            HubClock.shared.start()
            connectivity.start()
            await session.restore()
        }
        // 回到前景時相對時間立刻更新（背景時整分計時器停住）。
        .onChange(of: rootScenePhase) { _, phase in
            if phase == .active { HubClock.shared.refresh() }
        }
    }
}

/// 從 Keychain 還原登入時的畫面（通常一閃而過）。
private struct LaunchView: View {
    var body: some View {
        VStack(spacing: HubSpacing.m) {
            HubLogoMark(size: 72)
            ProgressView()
                .accessibilityLabel("正在還原登入狀態")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.hubBackground)
    }
}

/// 五個主要分頁。導覽、分頁列使用系統的 Liquid Glass。
struct MainTabView: View {
    @Environment(HubStore.self) private var hub
    @Environment(AppRouter.self) private var router
    @Environment(ConnectivityMonitor.self) private var connectivity
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.selectedTab) {
            Tab("總覽", systemImage: "house", value: AppTab.overview) {
                NavigationStack(path: $router.overviewPath) {
                    OverviewView()
                        .workspaceDestinations()
                        .taskDestinations()
                }
            }
            Tab("工作區", systemImage: "folder", value: AppTab.workspaces) {
                NavigationStack(path: $router.workspacesPath) {
                    WorkspaceListView()
                        .workspaceDestinations()
                        // 工作區詳情的「相關任務」（任務⇄工作區雙向關聯）。
                        .taskDestinations()
                }
            }
            Tab("記憶", systemImage: "brain", value: AppTab.memories) {
                NavigationStack(path: $router.memoriesPath) {
                    MemoriesView()
                        .memoryDestinations()
                        .memoryAccessDestinations()
                }
                .environment(\.memoryPath, $router.memoriesPath)
            }
            Tab("任務", systemImage: "checklist", value: AppTab.tasks) {
                NavigationStack(path: $router.tasksPath) {
                    TaskCenterView()
                        .taskDestinations()
                        .workspaceDestinations()
                }
            }
            Tab("設定", systemImage: "gearshape", value: AppTab.settings) {
                NavigationStack {
                    SettingsView()
                        .memoryAccessDestinations()
                }
            }
            // 伺服器回傳的、還在等核准的要求數（沒提供就不顯示）。
            .badge(PermissionRequest.awaitingCount(hub.overview.value?.permissionRequests, now: .now))
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .sensoryFeedback(.selection, trigger: router.selectedTab)
        .task {
            await hub.refreshOverviewIfStale()
        }
        .onChange(of: scenePhase) { _, phase in
            // 回到前景時視需要更新；不做高頻輪詢。
            if phase == .active {
                Task { await hub.refreshOverviewIfStale() }
                // Agent 管理只在打開過之後才跟著更新。
                if hub.agents.value != nil {
                    Task { await hub.refreshAgentsIfStale() }
                }
            }
        }
        .onChange(of: connectivity.isOnline) { _, online in
            // 斷線時失敗的讀取，網路回來就自動再試一次。
            if online, hub.overview.error != nil {
                Task { await hub.refreshOverview() }
            }
            if online, hub.agents.error != nil {
                Task { await hub.refreshAgents() }
            }
        }
    }
}

private struct MemoryPathKey: EnvironmentKey {
    static var defaultValue: Binding<NavigationPath>? { nil }
}

extension EnvironmentValues {
    /// 記憶詳情所在的導覽路徑（記憶分頁或圖譜的詳情 Sheet）。選單裡的「歷史版本」用它推進，
    /// 不用 navigationDestination(isPresented:)：那種推進跟路徑混用時，版本頁再點進去會推不上去。
    var memoryPath: Binding<NavigationPath>? {
        get { self[MemoryPathKey.self] }
        set { self[MemoryPathKey.self] = newValue }
    }
}

extension View {
    /// 記憶詳情、歷史版本（記憶分頁與圖譜的詳情 Sheet 共用）。
    func memoryDestinations() -> some View {
        self
            .navigationDestination(for: MemoryRoute.self) { route in
                MemoryDetailView(route: route)
            }
            .navigationDestination(for: MemoryVersionsRoute.self) { route in
                MemoryVersionsView(route: route)
            }
            .navigationDestination(for: MemoryVersionRoute.self) { route in
                MemoryVersionView(route: route)
            }
    }

    /// 共用任務詳情。
    func taskDestinations() -> some View {
        navigationDestination(for: TaskRoute.self) { route in
            CollaborationTaskDetailView(route: route)
        }
    }

    /// 工作區詳情與版本比較的導覽目的地（總覽、工作區兩個分頁共用）。
    func workspaceDestinations() -> some View {
        self
            .navigationDestination(for: WorkspaceRoute.self) { route in
                WorkspaceDetailView(route: route)
            }
            .navigationDestination(for: CompareRoute.self) { route in
                RevisionCompareView(route: route)
            }
    }
}
