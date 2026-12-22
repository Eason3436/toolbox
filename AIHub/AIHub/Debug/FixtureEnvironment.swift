#if DEBUG
import Foundation
import HubKit

/// 只在 DEBUG 編譯：UI 測試與 SwiftUI 預覽用的虛構資料。
/// Release 不會編進這個檔案（CI 會檢查 Release 執行檔裡沒有 `fixtureMarker`）。
/// 畫面會顯示「虛構資料（UI 測試）」提示，避免和真實連線混淆。
enum FixtureEnvironment {
    static let fixtureMarker = "AIHUB-FIXTURE-DATA-DEBUG-ONLY"

    enum Scenario: String {
        /// 有資料的正常情況。
        case populated
        /// 回應很慢（看讀取中的骨架）。
        case slow
        /// 開頭 1.5 秒內都回 503（自動重試後仍失敗），之後按「重試」成功。
        case flaky
        /// 伺服器說登入逾期（刷新後仍 401）。
        case expired
        /// 403。
        case forbidden
        /// 什麼都沒有。
        case empty
        /// 還沒輸入後端設定（第一次打開 App）。
        case unconfigured
        /// Agent 管理、記憶編輯：第一次送出時「別的地方」剛好也改了 → 409。
        case conflict
        /// 後端還沒有記憶庫功能（memory_access 回 400）。
        case noLibraries
    }

    @MainActor
    static func makeIfRequested(arguments: [String] = ProcessInfo.processInfo.arguments) -> AppEnvironment? {
        guard arguments.contains("-AIHubUITestFixtures") else { return nil }
        // 每次 UI 測試都從預設畫面開始（共用任務預設列表，不是上一個測試留下的看板）。
        UserDefaults.standard.removeObject(forKey: "taskInboxLayout")
        let scenario = value(after: "-AIHubFixtureScenario", in: arguments).flatMap(Scenario.init(rawValue:)) ?? .populated
        let signedOut = arguments.contains("-AIHubFixtureSignedOut")
        return make(scenario: scenario, signedOut: signedOut)
    }

    @MainActor
    static func make(scenario: Scenario = .populated, signedOut: Bool = false) -> AppEnvironment {
        let bundled = scenario == .unconfigured
            ? HubConfiguration(projectURL: nil, publishableKey: nil, nativeFunctionName: nil)
            : HubConfiguration(
                host: "fixture.invalid",
                publishableKey: "fixture-publishable-key",
                nativeFunctionName: nil
            )
        let backend = BackendSettings(bundled: bundled, storage: InMemoryBackendStorage())
        return build(backend: backend, scenario: scenario, signedOut: signedOut || scenario == .unconfigured)
    }

    /// 在 UI 測試裡存了後端設定：回到登入頁，之後照有資料的情況。
    @MainActor
    static func rebuilt(backend: BackendSettings) -> AppEnvironment {
        build(backend: backend, scenario: .populated, signedOut: true)
    }

    @MainActor
    private static func build(backend: BackendSettings, scenario: Scenario, signedOut: Bool) -> AppEnvironment {
        let session = AuthSession(
            accessToken: "fixture-access",
            refreshToken: "fixture-refresh",
            expiresAt: .now.addingTimeInterval(3600 * 24),
            userID: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
            email: "fixture.user@example.com"
        )
        let storage = InMemorySessionStorage(signedOut ? nil : session)
        let manager = SessionManager(auth: FixtureAuth(session: session), storage: storage)
        let api = FixtureHubAPI(scenario: scenario)
        return AppEnvironment(
            backend: backend,
            sessionManager: manager,
            api: api,
            memoryAPI: api,
            taskAPI: api,
            libraryAPI: api,
            probeTransport: FixtureProbeTransport(),
            isUsingFixtures: true
        )
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
}

/// 任何帳密都「登入」成虛構帳號（只在 UI 測試）。
struct FixtureAuth: AuthAPI {
    let session: AuthSession

    func signIn(email: String, password: String) async throws(AuthError) -> AuthSession {
        try? await Task.sleep(for: .milliseconds(400))
        if password == "wrong" { throw .invalidCredentials }
        return session
    }

    func refresh(refreshToken: String) async throws(AuthError) -> AuthSession { session }

    func signOut(accessToken: String) async {}
}

/// 檢查後端設定時回傳「有開 email 登入」，不連網。
struct FixtureProbeTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try? await Task.sleep(for: .milliseconds(300))
        let body = Data(#"{"external":{"email":true,"phone":false}}"#.utf8)
        return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }
}

/// 記錄第一次呼叫的時間（flaky 情境：開頭一段時間失敗，之後成功）。
/// 用時間而不是次數：App 啟動時可能自己多讀一次，不能讓錯誤畫面一閃就不見。
final class FixtureCallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var firstCall: Date?

    /// 距離第一次呼叫幾秒。
    func elapsed() -> TimeInterval {
        lock.withLock {
            let now = Date.now
            if firstCall == nil { firstCall = now }
            return now.timeIntervalSince(firstCall ?? now)
        }
    }
}

/// 虛構的 Agent 管理後端：記住設定與版本，版本不符回 409，跟真的 API 一樣只接受帶正確版本的寫入。
final class FixtureAgentBackend: @unchecked Sendable {
    private let lock = NSLock()
    private var agents: [ManagedAgent]
    private var audit: [AgentAuditEntry]
    private var writes = 0
    private let conflictOnFirstWrite: Bool

    init(conflictOnFirstWrite: Bool, now: Date = .now) {
        self.conflictOnFirstWrite = conflictOnFirstWrite
        agents = FixtureData.managedAgents(now: now)
        audit = FixtureData.agentAudit(now: now)
    }

    func snapshot() -> AgentsResponse {
        lock.withLock {
            AgentsResponse(agents: agents, profiles: FixtureData.agentProfiles, audit: audit, serverMaxRenewDays: 90, capturedAt: .now)
        }
    }

    func apply(_ update: AgentUpdate) throws(HubAPIError) {
        let result: Result<Void, HubAPIError> = lock.withLock {
            writes += 1
            guard let index = agents.firstIndex(where: { $0.id == update.agentID }) else {
                return .failure(.badRequest(serverMessage: "unknown agent"))
            }
            guard agents[index].manageable else {
                return .failure(.forbidden(serverMessage: "agent is not manageable"))
            }
            if conflictOnFirstWrite, writes == 1 {
                // 模擬另一個裝置剛好改了這個 Agent：版本往前，送來的舊版本就對不上。
                var other = agents[index]
                other.profile = "workspace"
                other.configVersion = Self.bumped(other.configVersion)
                agents[index] = other
                audit.insert(AgentAuditEntry(
                    id: "fixture-other-\(writes)", agentID: other.id, action: "agent_update", actor: "虛構：另一台裝置", at: .now,
                    changes: [.init(field: "profile", before: nil, after: .string("workspace"))]
                ), at: 0)
            }
            guard agents[index].configVersion == update.expectedConfigVersion else {
                return .failure(.conflict(serverMessage: "config_version mismatch"))
            }
            var agent = agents[index]
            var changes: [AgentAuditEntry.Change] = []
            if agent.profile != update.profile {
                changes.append(.init(field: "profile", before: agent.profile.map(JSONValue.string), after: .string(update.profile)))
            }
            if agent.enabled != update.enabled {
                changes.append(.init(field: "enabled", before: agent.enabled.map(JSONValue.bool), after: .bool(update.enabled)))
            }
            if let days = update.renewDays {
                changes.append(.init(field: "renew_days", before: nil, after: .number(Double(days))))
                agent.expiresAt = Date.now.addingTimeInterval(Double(days) * 24 * 3600)
            }
            agent.profile = update.profile
            agent.enabled = update.enabled
            agent.configVersion = Self.bumped(agent.configVersion)
            agents[index] = agent
            audit.insert(AgentAuditEntry(
                id: "fixture-write-\(writes)", agentID: agent.id, action: "agent_update", actor: "fixture.user@example.com", at: .now, changes: changes
            ), at: 0)
            return .success(())
        }
        try result.get()
    }

    private static func bumped(_ version: JSONValue?) -> JSONValue {
        switch version {
        case .number(let value)?: return .number(value + 1)
        case .string(let value)?: return .string(value + "+1")
        default: return .number(1)
        }
    }
}

/// 虛構的管理 API 回應。
struct FixtureHubAPI: HubAPI {
    let scenario: FixtureEnvironment.Scenario
    let calls = FixtureCallCounter()
    let agentBackend: FixtureAgentBackend
    /// 記憶、圖譜、共用任務（FixtureMemories.swift）。
    let collab: FixtureCollabBackend

    init(scenario: FixtureEnvironment.Scenario) {
        self.scenario = scenario
        agentBackend = FixtureAgentBackend(conflictOnFirstWrite: scenario == .conflict)
        collab = FixtureCollabBackend(conflictOnFirstWrite: scenario == .conflict, supportsLibraries: scenario != .noLibraries)
    }

    func agents() async throws(HubAPIError) -> AgentsResponse {
        try? await Task.sleep(for: scenario == .slow ? .seconds(4) : .milliseconds(300))
        switch scenario {
        case .forbidden: throw .forbidden(serverMessage: nil)
        case .expired: throw .sessionExpired
        case .empty, .unconfigured:
            return AgentsResponse(agents: [], profiles: FixtureData.agentProfiles, audit: [], serverMaxRenewDays: 90, capturedAt: .now)
        case .populated, .slow, .flaky, .conflict, .noLibraries:
            return agentBackend.snapshot()
        }
    }

    func updateAgent(_ update: AgentUpdate) async throws(HubAPIError) -> AgentUpdateResult {
        try? await Task.sleep(for: .milliseconds(500))
        try agentBackend.apply(update)
        return AgentUpdateResult()
    }

    func overview() async throws(HubAPIError) -> OverviewResponse {
        let elapsed = calls.elapsed()
        try? await Task.sleep(for: scenario == .slow ? .seconds(4) : .milliseconds(300))
        switch scenario {
        case .forbidden:
            throw .forbidden(serverMessage: nil)
        case .expired:
            throw .sessionExpired
        case .flaky where elapsed < 1.5:
            throw .server(status: 503)
        case .empty, .unconfigured:
            return OverviewResponse(
                capturedAt: .now, workspaces: [], workspaceCount: 0, revisionCount: 0, memoryCount: 0,
                taskCounts: [:], tasks: [], agents: [], preferences: nil, testGrants: []
            )
        case .populated, .slow, .flaky, .conflict, .noLibraries:
            return FixtureData.overview()
        }
    }

    func workspace(id: UUID, revision: Int?) async throws(HubAPIError) -> WorkspaceDetail {
        try? await Task.sleep(for: .milliseconds(250))
        guard let detail = FixtureData.detail(id: id, revision: revision) else {
            throw .forbidden(serverMessage: nil)
        }
        return detail
    }
}

/// 全部是虛構內容（標題都標「虛構」），跟真實工作區無關。
enum FixtureData {
    static let planID = UUID(uuidString: "6F1D2B9C-0A4E-4C55-9D7E-1A2B3C4D5E6F")!
    static let tripID = UUID(uuidString: "0B7A3C1D-2E4F-4A6B-8C9D-0E1F2A3B4C5D")!
    static let essayID = UUID(uuidString: "9C8B7A6D-5E4F-4321-8765-4321FEDCBA98")!

    static func overview(now: Date = .now) -> OverviewResponse {
        _ = FixtureEnvironment.fixtureMarker
        return OverviewResponse(
            capturedAt: now.addingTimeInterval(-40),
            workspaces: [
                WorkspaceSummary(id: planID, title: "虛構：週末讀書計畫", visibility: .private, revision: 3, lastEditor: "claude", lastActivity: now.addingTimeInterval(-60 * 12), syncMode: .milestone, pendingSteps: 2),
                WorkspaceSummary(id: essayID, title: "虛構：英文作文草稿", visibility: .private, revision: 3, lastEditor: "codex", lastActivity: now.addingTimeInterval(-3600 * 2), syncMode: .manual, pendingSteps: 1),
                WorkspaceSummary(id: tripID, title: "虛構：旅行清單", visibility: .private, revision: 0, lastEditor: nil, lastActivity: now.addingTimeInterval(-3600 * 50), syncMode: .manual, pendingSteps: nil),
            ],
            workspaceCount: 3,
            revisionCount: 5,
            memoryCount: 128,
            taskCounts: ["in_progress": 1, "pending": 3, "completed": 14, "needs_review": 1],
            tasks: [
                HubTask(id: "f-1", title: "虛構任務：整理參考資料", status: TaskStatus(rawValue: "in_progress"), assignedAgent: "dot", revision: 3, updatedAt: now.addingTimeInterval(-60 * 30)),
                HubTask(id: "f-2", title: "虛構任務：檢查第二週草稿", status: TaskStatus(rawValue: "pending"), assignedAgent: nil, revision: 1, updatedAt: now.addingTimeInterval(-3600 * 3)),
                HubTask(id: "f-3", title: "虛構任務：交叉比對要求", status: TaskStatus(rawValue: "needs_review"), assignedAgent: "codex", revision: 2, updatedAt: now.addingTimeInterval(-3600 * 20)),
                HubTask(id: "f-4", title: "虛構任務：建立第一版大綱", status: TaskStatus(rawValue: "completed"), assignedAgent: "claude", revision: 4, updatedAt: now.addingTimeInterval(-3600 * 30)),
            ],
            agents: [
                HubAgent(id: "dot", enabled: true, identityScope: .personal, lastSeen: now.addingTimeInterval(-60 * 8), capabilities: ["read_memory", "save_checkpoint", "resume_workspace"]),
                HubAgent(id: "claude", enabled: true, identityScope: .sharedAccount, lastSeen: nil, capabilities: ["resume_workspace", "save_checkpoint"]),
                HubAgent(id: "codex", enabled: false, identityScope: .personal, lastSeen: nil, capabilities: []),
            ],
            preferences: ContinuityPreferences(values: [
                "response_language": .string("zh-Hant-TW"),
                "response_style": .string("concise"),
                "continuity_goal": .string("切換 AI 時延續同一份工作情境"),
                "preserve_user_requirements": .bool(true),
                "reuse_accessible_context": .bool(true),
                "ask_when_ambiguous": .bool(true),
                "never_save_credentials": .bool(true),
                "revision": .number(2),
            ]),
            testGrants: [
                TestGrant(agent: "claude", title: "虛構：週末讀書計畫", revision: 2, expiresAt: now.addingTimeInterval(3600 * 30), active: true),
            ],
            permissionRequests: [
                PermissionRequest(
                    id: "fx-perm-1", agent: "codex", action: "memory_archive", target: "虛構：舊的命名規則",
                    reason: "這筆規則已經被新的取代，想封存避免混淆。", preview: "archive memory: 虛構：舊的命名規則",
                    risk: .destructive, scope: .once, state: .pending,
                    requestedAt: now.addingTimeInterval(-60 * 25), expiresAt: now.addingTimeInterval(3600 * 5)
                ),
                PermissionRequest(
                    id: "fx-perm-2", agent: "dot", action: "read_workspace", target: "虛構：週末讀書計畫",
                    risk: .safe, scope: .always, state: .approved, requestedAt: now.addingTimeInterval(-3600 * 30)
                ),
            ]
        )
    }

    /// 權限模式：照 V2 文件的四種，capability 是虛構的。
    static let agentProfiles: [AgentProfile] = [
        AgentProfile(id: "connection", capabilities: ["heartbeat"]),
        AgentProfile(id: "read_only", capabilities: ["heartbeat", "read_memory", "read_tasks"]),
        AgentProfile(id: "workspace", capabilities: ["heartbeat", "read_memory", "resume_workspace", "save_checkpoint"]),
        AgentProfile(id: "collaboration", capabilities: ["heartbeat", "read_memory", "resume_workspace", "save_checkpoint", "create_task", "handoff_task"]),
    ]

    static func managedAgents(now: Date) -> [ManagedAgent] {
        let day: TimeInterval = 24 * 3600
        return [
            ManagedAgent(
                id: "muse", enabled: true, identityScope: .personal,
                capabilities: ["heartbeat", "read_memory", "resume_workspace", "save_checkpoint", "create_task", "handoff_task"],
                lastSeen: now.addingTimeInterval(-60 * 6), credentialType: "oauth", bindingEnabled: true,
                expiresAt: now.addingTimeInterval(day * 40), validSessions: 2, manageable: true,
                profile: "collaboration", configVersion: .number(7)
            ),
            ManagedAgent(
                id: "dot", enabled: true, identityScope: .personal,
                capabilities: ["heartbeat", "read_memory", "read_tasks"],
                lastSeen: now.addingTimeInterval(-3600 * 2), credentialType: "bearer", bindingEnabled: false,
                expiresAt: now.addingTimeInterval(day * 3), validSessions: 1, manageable: true,
                profile: "read_only", configVersion: .string("v3")
            ),
            ManagedAgent(
                id: "claude", enabled: true, identityScope: .sharedAccount,
                capabilities: ["resume_workspace", "save_checkpoint"],
                lastSeen: nil, credentialType: "oauth", bindingEnabled: true,
                expiresAt: nil, validSessions: 0, manageable: false,
                profile: "workspace", configVersion: .number(2)
            ),
            ManagedAgent(
                id: "codex", enabled: false, identityScope: .personal,
                capabilities: ["heartbeat"],
                lastSeen: nil, credentialType: "bearer", bindingEnabled: false,
                expiresAt: now.addingTimeInterval(-day * 5), validSessions: 0, manageable: true,
                profile: "connection", configVersion: .number(4)
            ),
            // 0.6.0：同品牌多個連線（Registry 分組）、OAuth client ID、舊的停用紀錄。
            ManagedAgent(
                id: "claude_code", enabled: true, identityScope: .sharedAccount,
                capabilities: ["heartbeat", "resume_workspace", "save_checkpoint", "create_task"],
                lastSeen: now.addingTimeInterval(-60 * 3), credentialType: "oauth", bindingEnabled: true,
                expiresAt: now.addingTimeInterval(day * 20), validSessions: 1, manageable: false,
                profile: "collaboration", configVersion: .number(3)
            ),
            ManagedAgent(
                id: "duet", enabled: false, identityScope: .sharedAccount,
                capabilities: ["heartbeat"],
                lastSeen: nil, credentialType: "oauth", bindingEnabled: false,
                expiresAt: now.addingTimeInterval(-day * 30), validSessions: 0, manageable: false,
                profile: "connection", configVersion: .number(1)
            ),
            ManagedAgent(
                id: "dot_cloud_oauth_read", enabled: true, identityScope: .personal,
                capabilities: ["heartbeat", "read_memory", "read_tasks"],
                lastSeen: now.addingTimeInterval(-60 * 30), credentialType: "oauth", bindingEnabled: true,
                expiresAt: now.addingTimeInterval(day * 60), validSessions: 1, manageable: false,
                profile: "read_only", configVersion: .number(1)
            ),
            ManagedAgent(
                id: "chatgpt_oauth_read", enabled: true, identityScope: .personal,
                capabilities: ["heartbeat", "read_memory"],
                lastSeen: nil, credentialType: "oauth", bindingEnabled: true,
                expiresAt: now.addingTimeInterval(day * 25), validSessions: 1, manageable: false,
                profile: "read_only", configVersion: .number(1)
            ),
        ]
    }

    static func agentAudit(now: Date) -> [AgentAuditEntry] {
        [
            AgentAuditEntry(
                id: "fixture-a1", agentID: "muse", action: "agent_update", actor: "fixture.user@example.com",
                at: now.addingTimeInterval(-3600 * 3),
                changes: [.init(field: "profile", before: .string("workspace"), after: .string("collaboration"))]
            ),
            AgentAuditEntry(
                id: "fixture-a2", agentID: "codex", action: "agent_update", actor: "fixture.user@example.com",
                at: now.addingTimeInterval(-3600 * 30),
                changes: [.init(field: "enabled", before: .bool(true), after: .bool(false))],
                note: "虛構：暫停測試"
            ),
            AgentAuditEntry(
                id: "fixture-a3", agentID: "dot", action: "renew", actor: "fixture.user@example.com",
                at: now.addingTimeInterval(-3600 * 24 * 4),
                changes: [.init(field: "renew_days", before: nil, after: .number(7))]
            ),
        ]
    }

    static func detail(id: UUID, revision: Int?) -> WorkspaceDetail? {
        switch id {
        case planID: return plan(revision: revision)
        case essayID: return essay(revision: revision)
        case tripID:
            return WorkspaceDetail(
                workspace: WorkspaceInfo(id: tripID, title: "虛構：旅行清單", visibility: .private, syncMode: .manual),
                versions: [],
                version: nil
            )
        default: return nil
        }
    }

    private static func plan(revision: Int?) -> WorkspaceDetail {
        let now = Date.now
        let versions = [
            VersionSummary(revision: 1, actor: "dot", parentRevision: nil, createdAt: now.addingTimeInterval(-3600 * 26), summary: "初版：第一週"),
            VersionSummary(revision: 2, actor: "claude", parentRevision: 1, createdAt: now.addingTimeInterval(-3600 * 4), summary: "補上第二週與筆記要求"),
            VersionSummary(revision: 3, actor: "claude", parentRevision: 2, createdAt: now.addingTimeInterval(-60 * 12), summary: "調整第二週份量，加上週末複習"),
        ]
        let snapshots: [Int: WorkspaceSnapshot] = [
            1: WorkspaceSnapshot(
                draft: "週末讀書計畫（虛構）\n第一週：讀完第一章，寫下三個問題。\n每天晚上九點前結束。",
                requirements: [.string("每週至少兩小時")],
                sources: [.string("https://example.com/book")],
                summary: "初版：第一週",
                nextSteps: [.string("排第二週")]
            ),
            2: WorkspaceSnapshot(
                draft: "週末讀書計畫（虛構）\n第一週：讀完第一章，寫下三個問題。\n第二週：讀第二章並做筆記，筆記用自己的話重寫一次，不直接抄書。\n每天晚上九點前結束。",
                requirements: [.string("每週至少兩小時"), .object(["text": .string("筆記用繁體中文")])],
                sources: [.string("https://example.com/book"), .object(["title": .string("虛構書評"), "url": .string("https://example.org/review")])],
                summary: "補上第二週與筆記要求",
                nextSteps: [.string("確認第三週主題"), .string("把問題整理成清單")]
            ),
            3: WorkspaceSnapshot(
                draft: "週末讀書計畫（虛構）\n第一週：讀完第一章，寫下三個問題。\n第二週：讀第二章前半並做筆記。筆記用自己的話重寫一次，不直接抄書。\n週末：複習兩週的筆記，挑出還不懂的地方。\n每天晚上九點前結束。",
                requirements: [.string("每週至少兩小時"), .object(["text": .string("筆記用繁體中文")])],
                sources: [.string("https://example.com/book"), .object(["title": .string("虛構書評"), "url": .string("https://example.org/review")]), .string("圖書館借的參考書（紙本）")],
                summary: "調整第二週份量，加上週末複習",
                nextSteps: [.string("確認第三週主題"), .string("週日晚上檢查進度")]
            ),
        ]
        let shown = revision ?? 3
        let version = snapshots[shown].map { snapshot in
            WorkspaceVersion(revision: shown, actor: versions.first { $0.revision == shown }?.actor, createdAt: versions.first { $0.revision == shown }?.createdAt, snapshot: snapshot)
        }
        return WorkspaceDetail(
            workspace: WorkspaceInfo(id: planID, title: "虛構：週末讀書計畫", visibility: .private, syncMode: .milestone),
            versions: versions,
            version: version
        )
    }

    private static func essay(revision: Int?) -> WorkspaceDetail {
        let now = Date.now
        // 第 3 版接在第 1 版後面（不是第 2 版）：版本線會畫成分支，第 2 版不在最新版的路線上。
        let versions = [
            VersionSummary(revision: 3, actor: "codex", parentRevision: 1, createdAt: now.addingTimeInterval(-3600 * 2), summary: "從大綱另寫一版第一段"),
            VersionSummary(revision: 2, actor: "dot", parentRevision: 1, createdAt: now.addingTimeInterval(-3600 * 5), summary: "第一段初稿"),
            VersionSummary(revision: 1, actor: "chatgpt", parentRevision: nil, createdAt: now.addingTimeInterval(-3600 * 30), summary: "大綱"),
        ]
        let shown = revision ?? 3
        let snapshot: WorkspaceSnapshot
        switch shown {
        case 1:
            snapshot = WorkspaceSnapshot(draft: "Outline (fictional)\n1. Introduction\n2. Example\n3. Conclusion", requirements: [.string("150–180 words")], summary: "大綱")
        case 2:
            snapshot = WorkspaceSnapshot(draft: "Outline (fictional)\n1. Introduction — why small habits matter.\n2. Example\n3. Conclusion", requirements: [.string("150–180 words"), .string("Use one personal example")], summary: "第一段初稿", nextSteps: [.string("Write paragraph 2")])
        default:
            snapshot = WorkspaceSnapshot(draft: "Outline (fictional)\n1. Introduction — small habits add up over a year.\n2. Example\n3. Conclusion", requirements: [.string("150–180 words"), .string("Use one personal example")], summary: "從大綱另寫一版第一段", nextSteps: [.string("Pick one of the two openings")])
        }
        return WorkspaceDetail(
            workspace: WorkspaceInfo(id: essayID, title: "虛構：英文作文草稿", visibility: .private, syncMode: .manual),
            versions: versions,
            version: WorkspaceVersion(revision: shown, actor: versions.first { $0.revision == shown }?.actor, createdAt: versions.first { $0.revision == shown }?.createdAt, snapshot: snapshot)
        )
    }
}
#endif
