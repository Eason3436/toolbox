import Foundation
import HubKit

/// 依賴注入：設定、登入、資料、路由、網路狀態。
/// Release 只有 `live()`：沒有展示資料、沒有 mock fallback。
@MainActor
final class AppEnvironment {
    let backend: BackendSettings
    let configuration: HubConfiguration
    let session: SessionStore
    let hub: HubStore
    /// 記憶管理與記憶圖譜（V3／V4）。
    let memories: MemoryStore
    /// 共用任務中心（V5）。
    let taskCenter: TaskCenterStore
    /// 記憶庫分類與各 Agent 的記憶庫權限。
    let memoryAccess: MemoryAccessStore
    let router: AppRouter
    let connectivity: ConnectivityMonitor
    /// 儲存後端設定前，用來確認網址和 key（只讀 Auth 的公開設定）。
    let probe: BackendProbe
    /// 只有 DEBUG 的 UI 測試／預覽會是 true；畫面會加上「虛構資料」標示。
    let isUsingFixtures: Bool

    init(
        backend: BackendSettings,
        sessionManager: SessionManager,
        api: any HubAPI,
        memoryAPI: any MemoryAPI,
        taskAPI: any TaskCenterAPI,
        libraryAPI: any MemoryLibraryAPI,
        probeTransport: any HTTPTransport,
        isUsingFixtures: Bool
    ) {
        self.backend = backend
        let configuration = backend.configuration
        self.configuration = configuration
        self.isUsingFixtures = isUsingFixtures
        probe = BackendProbe(transport: probeTransport)
        session = SessionStore(manager: sessionManager, canSignIn: configuration.isAuthConfigured)
        hub = HubStore(api: api)
        memories = MemoryStore(api: memoryAPI)
        taskCenter = TaskCenterStore(api: taskAPI)
        memoryAccess = MemoryAccessStore(api: libraryAPI)
        router = AppRouter()
        connectivity = ConnectivityMonitor()

        let hub = self.hub
        let memories = self.memories
        let taskCenter = self.taskCenter
        let memoryAccess = self.memoryAccess
        let router = self.router
        let session = self.session
        session.onSignedOut = {
            hub.reset()
            memories.reset()
            taskCenter.reset()
            memoryAccess.reset()
            router.reset()
        }
        let expire: @MainActor () -> Void = {
            Task { await session.sessionDidExpire() }
        }
        hub.onSessionExpired = expire
        memories.onSessionExpired = expire
        taskCenter.onSessionExpired = expire
        memoryAccess.onSessionExpired = expire
        memoryAccess.onMemoriesMoved = { memories.noteExternalChange() }
    }

    /// 正式設定：App 裡輸入的或 Info.plist 的後端值、Keychain、URLSession（ephemeral，不寫磁碟快取）。
    static func live(backend: BackendSettings) -> AppEnvironment {
        let configuration = backend.configuration
        let transport = URLSessionTransport.makeEphemeral()
        let auth = GoTrueAuthClient(configuration: configuration, transport: transport)
        let manager = SessionManager(auth: auth, storage: KeychainSessionStorage())
        let api = HubAPIClient(configuration: configuration, transport: transport, tokens: manager)
        return AppEnvironment(
            backend: backend,
            sessionManager: manager,
            api: api,
            memoryAPI: api,
            taskAPI: api,
            libraryAPI: api,
            probeTransport: transport,
            isUsingFixtures: false
        )
    }

    static func make() -> AppEnvironment {
        #if DEBUG
        if let fixtures = FixtureEnvironment.makeIfRequested() {
            return fixtures
        }
        #endif
        let backend = BackendSettings(bundled: .fromMainBundle(), storage: KeychainBackendStorage())
        return live(backend: backend)
    }

    /// 後端設定改了：照新設定重建。舊的登入 session 屬於舊專案，一併清除。
    /// 只在登出狀態下能改設定（設定畫面只從登入頁打開）。
    func rebuilt() -> AppEnvironment {
        connectivity.stop()
        #if DEBUG
        if isUsingFixtures {
            return FixtureEnvironment.rebuilt(backend: backend)
        }
        #endif
        try? KeychainSessionStorage().clear()
        return .live(backend: backend)
    }
}
