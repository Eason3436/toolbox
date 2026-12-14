import XCTest
import HubKit
@testable import AIHub

// App 層的狀態測試：用獨立的虛構資料（不共用 UI 測試的 FixtureEnvironment），
// 不連網、不讀真實後端。

// MARK: - 測試用替身

/// 照順序回傳預先排好的結果，記錄呼叫次數。
actor StubHubAPI: HubAPI {
    private var overviewResults: [Result<OverviewResponse, HubAPIError>]
    private var detailResults: [Result<WorkspaceDetail, HubAPIError>]
    private var agentsResults: [Result<AgentsResponse, HubAPIError>]
    private var updateResults: [Result<AgentUpdateResult, HubAPIError>]
    private let delay: Duration
    private(set) var overviewCalls = 0
    private(set) var detailRequests: [Int?] = []
    private(set) var agentsCalls = 0
    private(set) var updates: [AgentUpdate] = []

    init(
        overview: [Result<OverviewResponse, HubAPIError>] = [],
        details: [Result<WorkspaceDetail, HubAPIError>] = [],
        agents: [Result<AgentsResponse, HubAPIError>] = [],
        updates: [Result<AgentUpdateResult, HubAPIError>] = [],
        delay: Duration = .zero
    ) {
        overviewResults = overview
        detailResults = details
        agentsResults = agents
        updateResults = updates
        self.delay = delay
    }

    func agents() async throws(HubAPIError) -> AgentsResponse {
        agentsCalls += 1
        if delay > .zero { try? await Task.sleep(for: delay) }
        let result = agentsResults.isEmpty ? .failure(.server(status: 500)) : agentsResults.removeFirst()
        return try result.get()
    }

    func updateAgent(_ update: AgentUpdate) async throws(HubAPIError) -> AgentUpdateResult {
        updates.append(update)
        let result = updateResults.isEmpty ? .failure(.server(status: 500)) : updateResults.removeFirst()
        return try result.get()
    }

    func overview() async throws(HubAPIError) -> OverviewResponse {
        overviewCalls += 1
        if delay > .zero { try? await Task.sleep(for: delay) }
        let result = overviewResults.isEmpty ? .failure(.server(status: 500)) : overviewResults.removeFirst()
        return try result.get()
    }

    func workspace(id: UUID, revision: Int?) async throws(HubAPIError) -> WorkspaceDetail {
        detailRequests.append(revision)
        if delay > .zero { try? await Task.sleep(for: delay) }
        let result = detailResults.isEmpty ? .failure(.server(status: 500)) : detailResults.removeFirst()
        return try result.get()
    }
}

struct StubAuth: AuthAPI {
    let session: AuthSession

    func signIn(email: String, password: String) async throws(AuthError) -> AuthSession {
        guard password == "correct-horse" else { throw .invalidCredentials }
        return session
    }

    func refresh(refreshToken: String) async throws(AuthError) -> AuthSession {
        throw .refreshTokenInvalid
    }

    func signOut(accessToken: String) async {}
}

enum Sample {
    static let workspaceID = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
    static let userID = UUID(uuidString: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE")!

    static func overview(workspaceCount: Int? = 1) -> OverviewResponse {
        OverviewResponse(
            capturedAt: Date(timeIntervalSince1970: 1_800_000_000),
            workspaces: [
                WorkspaceSummary(id: workspaceID, title: "測試用工作區", visibility: .private, revision: 2, lastEditor: "dot", lastActivity: nil, syncMode: .manual, pendingSteps: 1),
            ],
            workspaceCount: workspaceCount,
            revisionCount: 2,
            memoryCount: 7,
            taskCounts: ["pending": 1],
            tasks: [],
            agents: [],
            preferences: nil,
            testGrants: []
        )
    }

    static func detail(showing revision: Int?) -> WorkspaceDetail {
        let versions = [
            VersionSummary(revision: 1, actor: "dot", parentRevision: nil, createdAt: nil, summary: "第一版"),
            VersionSummary(revision: 2, actor: "claude", parentRevision: 1, createdAt: nil, summary: "第二版"),
        ]
        let version = revision.map {
            WorkspaceVersion(revision: $0, actor: nil, createdAt: nil, snapshot: WorkspaceSnapshot(draft: "第 \($0) 版內容"))
        }
        return WorkspaceDetail(
            workspace: WorkspaceInfo(id: workspaceID, title: "測試用工作區", visibility: .private, syncMode: .manual),
            versions: versions,
            version: version
        )
    }

    static func agents(profile: String = "collaboration", version: Int = 7) -> AgentsResponse {
        AgentsResponse(
            agents: [
                ManagedAgent(
                    id: "muse", enabled: true, identityScope: .personal, capabilities: [], lastSeen: nil,
                    credentialType: "oauth", bindingEnabled: true, expiresAt: nil, validSessions: 1,
                    manageable: true, profile: profile, configVersion: .number(Double(version))
                ),
            ],
            profiles: AgentProfile.documented,
            audit: [],
            serverMaxRenewDays: 30
        )
    }

    static func update(renewDays: Int? = nil) -> AgentUpdate {
        AgentUpdate(agentID: "muse", enabled: true, profile: "read_only", expectedConfigVersion: .number(7), renewDays: renewDays)
    }

    static func session(expiresIn: TimeInterval = 3600) -> AuthSession {
        AuthSession(
            accessToken: "test-access",
            refreshToken: "test-refresh",
            expiresAt: Date.now.addingTimeInterval(expiresIn),
            userID: userID,
            email: "tester@example.com"
        )
    }
}

// MARK: - HubStore

@MainActor
final class HubStoreTests: XCTestCase {
    func testSuccessfulRefreshStoresValueAndTime() async {
        let api = StubHubAPI(overview: [.success(Sample.overview())])
        let store = HubStore(api: api)
        await store.refreshOverview()
        XCTAssertEqual(store.overview.value?.memoryCount, 7)
        XCTAssertNotNil(store.overview.fetchedAt)
        XCTAssertNil(store.overview.error)
        XCTAssertFalse(store.overview.isLoading)
    }

    func testFailureKeepsPreviousDataAndRecordsError() async {
        let api = StubHubAPI(overview: [.success(Sample.overview()), .failure(.offline)])
        let store = HubStore(api: api)
        await store.refreshOverview()
        await store.refreshOverview()
        XCTAssertNotNil(store.overview.value, "離線時保留上次的資料")
        XCTAssertEqual(store.overview.error, .offline)
        guard case .loaded = store.overview.phase else { return XCTFail("有舊資料時要顯示舊資料") }
    }

    func testForbiddenIsAnErrorNotEmptyData() async {
        let api = StubHubAPI(overview: [.failure(.forbidden(serverMessage: nil))])
        let store = HubStore(api: api)
        await store.refreshOverview()
        XCTAssertNil(store.overview.value)
        guard case .failed(.forbidden) = store.overview.phase else {
            return XCTFail("403 不能被當成空資料")
        }
    }

    /// 伺服器錯誤顯示原因；使用者按「重試」會真的再送一次請求，成功就換成資料。
    func testServerErrorThenManualRetrySucceeds() async {
        let api = StubHubAPI(overview: [.failure(.server(status: 503)), .success(Sample.overview())])
        let store = HubStore(api: api)
        await store.refreshOverview()
        guard case .failed(.server(status: 503)) = store.overview.phase else {
            return XCTFail("503 要顯示錯誤，不是空資料")
        }
        XCTAssertTrue(HubAPIError.server(status: 503).allowsManualRetry)
        await store.refreshOverview()
        XCTAssertEqual(store.overview.value?.memoryCount, 7)
        XCTAssertNil(store.overview.error)
        let calls = await api.overviewCalls
        XCTAssertEqual(calls, 2)
    }

    /// 重新整理一定送出新的請求（不因為資料還新就略過）。
    func testManualRefreshAlwaysHitsTheServer() async {
        let api = StubHubAPI(overview: [.success(Sample.overview()), .success(Sample.overview(workspaceCount: 5))])
        let store = HubStore(api: api)
        await store.refreshOverview()
        await store.refreshOverview()
        XCTAssertEqual(store.overview.value?.workspaceCount, 5)
        let calls = await api.overviewCalls
        XCTAssertEqual(calls, 2)
    }

    /// 工作區詳情遇到登入逾期也會回登入頁。
    func testDetailSessionExpiredNotifies() async {
        let api = StubHubAPI(details: [.failure(.sessionExpired)])
        let store = HubStore(api: api)
        var expired = false
        store.onSessionExpired = { expired = true }
        do throws(HubAPIError) {
            _ = try await store.fetchDetail(id: Sample.workspaceID, revision: nil)
            XCTFail("應該丟出 sessionExpired")
        } catch {
            XCTAssertEqual(error, .sessionExpired)
        }
        XCTAssertTrue(expired)
    }

    func testSessionExpiredNotifiesInsteadOfShowingError() async {
        let api = StubHubAPI(overview: [.failure(.sessionExpired)])
        let store = HubStore(api: api)
        var expired = false
        store.onSessionExpired = { expired = true }
        await store.refreshOverview()
        XCTAssertTrue(expired)
        XCTAssertNil(store.overview.error)
    }

    func testConcurrentRefreshesShareOneRequest() async {
        let api = StubHubAPI(overview: [.success(Sample.overview()), .success(Sample.overview())], delay: .milliseconds(150))
        let store = HubStore(api: api)
        async let first: Void = store.refreshOverview()
        async let second: Void = store.refreshOverview()
        _ = await (first, second)
        let calls = await api.overviewCalls
        XCTAssertEqual(calls, 1)
    }

    func testRefreshIfStaleSkipsFreshData() async {
        let api = StubHubAPI(overview: [.success(Sample.overview()), .success(Sample.overview())])
        let store = HubStore(api: api)
        await store.refreshOverviewIfStale()
        await store.refreshOverviewIfStale()
        let calls = await api.overviewCalls
        XCTAssertEqual(calls, 1)
    }

    func testResetDiscardsLateResponse() async {
        let api = StubHubAPI(overview: [.success(Sample.overview())], delay: .milliseconds(200))
        let store = HubStore(api: api)
        let pending = Task { await store.refreshOverview() }
        try? await Task.sleep(for: .milliseconds(30))
        store.reset()
        await pending.value
        XCTAssertNil(store.overview.value, "登出後晚回來的資料不能出現")
    }

    func testDetailIsCachedByRequestedAndResolvedRevision() async throws {
        let api = StubHubAPI(details: [.success(Sample.detail(showing: 2))])
        let store = HubStore(api: api)
        _ = try await store.fetchDetail(id: Sample.workspaceID, revision: nil)
        XCTAssertNotNil(store.cachedDetail(id: Sample.workspaceID, revision: nil))
        XCTAssertNotNil(store.cachedDetail(id: Sample.workspaceID, revision: 2))
        XCTAssertNil(store.cachedDetail(id: Sample.workspaceID, revision: 1))
        store.reset()
        XCTAssertNil(store.cachedDetail(id: Sample.workspaceID, revision: 2))
    }
}

// MARK: - Agent 管理

@MainActor
final class AgentStoreTests: XCTestCase {
    func testLoadAgents() async {
        let api = StubHubAPI(agents: [.success(Sample.agents())])
        let store = HubStore(api: api)
        await store.refreshAgents()
        XCTAssertEqual(store.agents.value?.agents.map(\.id), ["muse"])
        XCTAssertNil(store.agents.error)
    }

    func testSaveReloadsLatestSettings() async {
        let api = StubHubAPI(
            overview: [.success(Sample.overview())],
            agents: [.success(Sample.agents()), .success(Sample.agents(profile: "read_only", version: 8))],
            updates: [.success(AgentUpdateResult())]
        )
        let store = HubStore(api: api)
        await store.refreshAgents()
        let outcome = await store.saveAgent(Sample.update())
        XCTAssertEqual(outcome, .saved)
        XCTAssertEqual(store.agents.value?.agent(id: "muse")?.profile, "read_only", "成功後顯示重新讀取的設定")
        XCTAssertEqual(store.agents.value?.agent(id: "muse")?.configVersion, .number(8))
        let calls = await api.agentsCalls
        XCTAssertEqual(calls, 2)
        XCTAssertNil(store.savingAgentID)
    }

    func testConflictReloadsWithoutResending() async {
        let api = StubHubAPI(
            agents: [.success(Sample.agents()), .success(Sample.agents(profile: "workspace", version: 9))],
            updates: [.failure(.conflict(serverMessage: nil)), .success(AgentUpdateResult())]
        )
        let store = HubStore(api: api)
        await store.refreshAgents()
        let outcome = await store.saveAgent(Sample.update())
        XCTAssertEqual(outcome, .conflict(.conflict(serverMessage: nil)))
        let updates = await api.updates
        XCTAssertEqual(updates.count, 1, "409 不重送、不覆蓋")
        XCTAssertEqual(store.agents.value?.agent(id: "muse")?.profile, "workspace", "已載入伺服器上的最新設定")
    }

    func testUncertainFailureReloads() async {
        let api = StubHubAPI(
            agents: [.success(Sample.agents()), .success(Sample.agents(version: 8))],
            updates: [.failure(.timedOut)]
        )
        let store = HubStore(api: api)
        await store.refreshAgents()
        let outcome = await store.saveAgent(Sample.update())
        XCTAssertEqual(outcome, .failed(.timedOut, uncertain: true))
        let calls = await api.agentsCalls
        XCTAssertEqual(calls, 2, "結果不確定時重新讀取")
    }

    func testForbiddenWriteDoesNotReload() async {
        let api = StubHubAPI(agents: [.success(Sample.agents())], updates: [.failure(.forbidden(serverMessage: "no"))])
        let store = HubStore(api: api)
        await store.refreshAgents()
        let outcome = await store.saveAgent(Sample.update())
        XCTAssertEqual(outcome, .failed(.forbidden(serverMessage: "no"), uncertain: false))
        let calls = await api.agentsCalls
        XCTAssertEqual(calls, 1)
    }

    func testRenewDaysAboveServerLimitIsNotSent() async {
        let api = StubHubAPI(agents: [.success(Sample.agents())])
        let store = HubStore(api: api)
        await store.refreshAgents()
        let outcome = await store.saveAgent(Sample.update(renewDays: 45))
        guard case .failed(.invalidInput, uncertain: false) = outcome else { return XCTFail("\(outcome)") }
        let updates = await api.updates
        XCTAssertTrue(updates.isEmpty, "超過伺服器的 max_renew_days（30）就不送")
    }

    func testSessionExpiredDuringSaveReturnsToLogin() async {
        let api = StubHubAPI(agents: [.success(Sample.agents())], updates: [.failure(.sessionExpired)])
        let store = HubStore(api: api)
        var expired = false
        store.onSessionExpired = { expired = true }
        await store.refreshAgents()
        let outcome = await store.saveAgent(Sample.update())
        XCTAssertEqual(outcome, .abandoned)
        XCTAssertTrue(expired)
    }

    func testResetClearsAgents() async {
        let api = StubHubAPI(agents: [.success(Sample.agents())])
        let store = HubStore(api: api)
        await store.refreshAgents()
        store.reset()
        XCTAssertNil(store.agents.value)
    }
}

// MARK: - WorkspaceDetailModel

@MainActor
final class WorkspaceDetailModelTests: XCTestCase {
    func testLatestThenHistoryVersion() async {
        let api = StubHubAPI(details: [.success(Sample.detail(showing: 2)), .success(Sample.detail(showing: 1))])
        let store = HubStore(api: api)
        let model = WorkspaceDetailModel(workspaceID: Sample.workspaceID)

        await model.load(using: store)
        XCTAssertEqual(model.state.value?.version?.revision, 2)
        XCTAssertEqual(model.latestRevision, 2)
        XCTAssertFalse(model.isViewingHistory)
        XCTAssertEqual(model.defaultComparePair()?.base, 1)
        XCTAssertEqual(model.defaultComparePair()?.target, 2)

        model.selectedRevision = 1
        await model.load(using: store)
        XCTAssertEqual(model.state.value?.version?.revision, 1)
        XCTAssertTrue(model.isViewingHistory)
        let requests = await api.detailRequests
        XCTAssertEqual(requests, [nil, 1])
    }

    func testCachedHistoryVersionIsNotRefetched() async {
        let api = StubHubAPI(details: [.success(Sample.detail(showing: 1))])
        let store = HubStore(api: api)
        let model = WorkspaceDetailModel(workspaceID: Sample.workspaceID)
        model.selectedRevision = 1
        await model.load(using: store)
        await model.load(using: store)
        let requests = await api.detailRequests
        XCTAssertEqual(requests, [1])
    }

    func testNullVersionIsLoadedNotAnError() async {
        let api = StubHubAPI(details: [.success(Sample.detail(showing: nil))])
        let store = HubStore(api: api)
        let model = WorkspaceDetailModel(workspaceID: Sample.workspaceID)
        await model.load(using: store)
        XCTAssertNil(model.state.error)
        XCTAssertNotNil(model.state.value)
        XCTAssertNil(model.state.value?.version)
    }

    func testFailedHistoryLoadDoesNotShowOtherVersion() async {
        let api = StubHubAPI(details: [.success(Sample.detail(showing: 2)), .failure(.offline)])
        let store = HubStore(api: api)
        let model = WorkspaceDetailModel(workspaceID: Sample.workspaceID)
        await model.load(using: store)
        model.selectedRevision = 1
        await model.load(using: store)
        XCTAssertNil(model.state.value, "讀不到第 1 版時不能繼續顯示第 2 版的內容")
        XCTAssertEqual(model.state.error, .offline)
    }
}

// MARK: - SessionStore

@MainActor
final class SessionStoreTests: XCTestCase {
    private func makeStore(stored: AuthSession? = nil) -> (SessionStore, InMemorySessionStorage) {
        let storage = InMemorySessionStorage(stored)
        let manager = SessionManager(auth: StubAuth(session: Sample.session()), storage: storage)
        return (SessionStore(manager: manager, canSignIn: true), storage)
    }

    func testRestoreWithoutSessionShowsLogin() async {
        let (store, _) = makeStore()
        await store.restore()
        XCTAssertEqual(store.phase, .signedOut(nil))
    }

    func testRestoreExpiredSessionExplainsWhy() async {
        let (store, storage) = makeStore(stored: Sample.session(expiresIn: -10))
        await store.restore()
        XCTAssertEqual(store.phase, .signedOut(.expired))
        XCTAssertNil(try storage.load())
    }

    func testSignInSuccessStoresSessionAndShowsAccount() async throws {
        let (store, storage) = makeStore()
        await store.restore()
        await store.signIn(email: "tester@example.com", password: "correct-horse")
        XCTAssertEqual(store.account?.userID, Sample.userID)
        XCTAssertNotNil(try storage.load())
        XCTAssertNil(store.signInError)
    }

    func testWrongPasswordShowsErrorAndStaysSignedOut() async {
        let (store, _) = makeStore()
        await store.restore()
        await store.signIn(email: "tester@example.com", password: "nope")
        XCTAssertEqual(store.signInError, .invalidCredentials)
        XCTAssertNil(store.account)
    }

    func testSignOutClearsSessionAndData() async throws {
        let (store, storage) = makeStore(stored: Sample.session())
        await store.restore()
        var cleared = false
        store.onSignedOut = { cleared = true }
        await store.signOut()
        XCTAssertTrue(cleared)
        XCTAssertEqual(store.phase, .signedOut(.userInitiated))
        XCTAssertNil(try storage.load())
    }

    func testExpiryWhileSignedInReturnsToLogin() async throws {
        let (store, storage) = makeStore(stored: Sample.session())
        await store.restore()
        var cleared = false
        store.onSignedOut = { cleared = true }
        await store.sessionDidExpire()
        XCTAssertEqual(store.phase, .signedOut(.expired))
        XCTAssertTrue(cleared, "逾期時清掉畫面資料")
        XCTAssertNil(try storage.load(), "逾期時清掉 Keychain 裡的 session")
        XCTAssertEqual(store.rememberedEmail, "tester@example.com", "重新登入時 email 先帶好")
    }

    func testSignInAgainAfterForbidden() async {
        let (store, _) = makeStore(stored: Sample.session())
        await store.restore()
        await store.signInAgain()
        XCTAssertEqual(store.phase, .signedOut(.reauthenticate))
        XCTAssertEqual(store.rememberedEmail, "tester@example.com")
        await store.signIn(email: "tester@example.com", password: "correct-horse")
        XCTAssertNotNil(store.account)
        XCTAssertNil(store.rememberedEmail)
    }

    func testUserSignOutForgetsEmail() async {
        let (store, _) = makeStore(stored: Sample.session())
        await store.restore()
        await store.sessionDidExpire()
        XCTAssertNotNil(store.rememberedEmail)
        await store.signIn(email: "tester@example.com", password: "correct-horse")
        await store.signOut()
        XCTAssertNil(store.rememberedEmail)
    }
}

// MARK: - 設定與正式環境

@MainActor
final class ReleaseSafetyTests: XCTestCase {
    /// 編進 App 的設定不能指到只允許本機網頁的 V1，也不能放 secret key。
    func testBundledConfigurationIsSafe() {
        let configuration = HubConfiguration.fromMainBundle()
        XCTAssertNotEqual(configuration.apiStatus, .webOnlyEndpoint)
        XCTAssertFalse(configuration.looksLikeSecretKey)
        if let host = configuration.projectURL?.host() {
            XCTAssertFalse(host.contains("localhost") || host.contains("127.0.0.1"))
        }
    }

    /// 正式環境不使用虛構資料。
    func testLiveEnvironmentNeverUsesFixtures() {
        let backend = BackendSettings(bundled: .fromMainBundle(), storage: InMemoryBackendStorage())
        let environment = AppEnvironment.live(backend: backend)
        XCTAssertFalse(environment.isUsingFixtures)
    }
}

// MARK: - 後端設定

@MainActor
final class BackendSettingsTests: XCTestCase {
    private let empty = HubConfiguration(projectURL: nil, publishableKey: nil, nativeFunctionName: nil)
    private let input = BackendInput(host: "example-project.supabase.co", publishableKey: "sb_publishable_test")

    func testNothingConfiguredByDefault() {
        let settings = BackendSettings(bundled: empty, storage: InMemoryBackendStorage())
        XCTAssertEqual(settings.source, .none)
        XCTAssertFalse(settings.configuration.isAuthConfigured)
    }

    func testAppInputConnectsToDeployedNativeAPI() throws {
        let settings = BackendSettings(bundled: empty, storage: InMemoryBackendStorage())
        try settings.save(input)
        XCTAssertEqual(settings.source, .app)
        XCTAssertTrue(settings.configuration.isAuthConfigured)
        XCTAssertEqual(settings.configuration.projectURL?.host(), "example-project.supabase.co")
        XCTAssertEqual(
            settings.configuration.apiStatus,
            .ready(URL(string: "https://example-project.supabase.co/functions/v1/ai-hub-ios")!),
            "App 裡輸入的專案直接接已部署的 ai-hub-ios"
        )
    }

    func testStoredSettingsAreLoadedAndCleared() {
        let storage = InMemoryBackendStorage(input)
        let settings = BackendSettings(bundled: empty, storage: storage)
        XCTAssertEqual(settings.stored, input)
        settings.clear()
        XCTAssertNil(settings.stored)
        XCTAssertNil(storage.load())
        XCTAssertEqual(settings.source, .none)
    }

    func testEnvironmentUsesAppInput() throws {
        let settings = BackendSettings(bundled: empty, storage: InMemoryBackendStorage())
        XCTAssertFalse(AppEnvironment.live(backend: settings).session.canSignIn)
        try settings.save(input)
        XCTAssertTrue(AppEnvironment.live(backend: settings).session.canSignIn)
    }
}

// MARK: - Keychain

final class KeychainSessionStorageTests: XCTestCase {
    func testRoundTripAndClear() throws {
        let storage = KeychainSessionStorage(service: "com.eason3436.aihub.tests.\(UUID().uuidString)")
        do {
            try storage.save(Sample.session())
        } catch KeychainSessionStorage.KeychainError.unexpectedStatus(let status) where status == errSecMissingEntitlement {
            throw XCTSkip("未簽名的模擬器測試沒有 Keychain 權限（\(status)）")
        }
        XCTAssertEqual(try storage.load()?.userID, Sample.userID)
        try storage.save(Sample.session(expiresIn: 7200))
        XCTAssertNotNil(try storage.load())
        try storage.clear()
        XCTAssertNil(try storage.load())
    }
}
