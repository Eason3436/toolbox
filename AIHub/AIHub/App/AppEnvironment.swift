import Foundation
import HubKit

/// 依賴注入：設定、登入、資料、路由、網路狀態。
/// Release 只有 `live()`：沒有展示資料、沒有 mock fallback。
@MainActor
final class AppEnvironment {
    let configuration: HubConfiguration
    let session: SessionStore
    let hub: HubStore
    let router: AppRouter
    let connectivity: ConnectivityMonitor
    /// 只有 DEBUG 的 UI 測試／預覽會是 true；畫面會加上「虛構資料」標示。
    let isUsingFixtures: Bool

    init(configuration: HubConfiguration, sessionManager: SessionManager, api: any HubAPI, isUsingFixtures: Bool) {
        self.configuration = configuration
        self.isUsingFixtures = isUsingFixtures
        session = SessionStore(manager: sessionManager, canSignIn: configuration.isAuthConfigured || isUsingFixtures)
        hub = HubStore(api: api)
        router = AppRouter()
        connectivity = ConnectivityMonitor()

        let hub = self.hub
        let router = self.router
        let session = self.session
        session.onSignedOut = {
            hub.reset()
            router.reset()
        }
        hub.onSessionExpired = {
            Task { await session.sessionDidExpire() }
        }
    }

    /// 正式設定：Info.plist 的後端值、Keychain、URLSession（ephemeral，不寫磁碟快取）。
    static func live() -> AppEnvironment {
        let configuration = HubConfiguration.fromMainBundle()
        let transport = URLSessionTransport.makeEphemeral()
        let auth = GoTrueAuthClient(configuration: configuration, transport: transport)
        let manager = SessionManager(auth: auth, storage: KeychainSessionStorage())
        let api = HubAPIClient(configuration: configuration, transport: transport, tokens: manager)
        return AppEnvironment(configuration: configuration, sessionManager: manager, api: api, isUsingFixtures: false)
    }

    static func make() -> AppEnvironment {
        #if DEBUG
        if let fixtures = FixtureEnvironment.makeIfRequested() {
            return fixtures
        }
        #endif
        return live()
    }
}
