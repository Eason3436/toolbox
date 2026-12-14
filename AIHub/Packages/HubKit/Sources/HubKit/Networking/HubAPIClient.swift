import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 原生管理 API `ai-hub-ios`：唯讀的 overview／workspace（V1），加上 Agent 管理的 agents／agent_update（V2）。
public protocol HubAPI: Sendable {
    func overview() async throws(HubAPIError) -> OverviewResponse
    func workspace(id: UUID, revision: Int?) async throws(HubAPIError) -> WorkspaceDetail
    /// Agent 管理資料：agents、profiles、audit、max_renew_days。
    func agents() async throws(HubAPIError) -> AgentsResponse
    /// 更新一個 Agent 的設定。寫入不自動重送；409 代表版本衝突。
    func updateAgent(_ update: AgentUpdate) async throws(HubAPIError) -> AgentUpdateResult
}

/// 自動重試的設定：只對 429／5xx／暫時性網路錯誤，有上限、可取消。
public struct RetryPolicy: Sendable {
    public var maxAttempts: Int
    public var baseDelay: Duration
    public var maxDelay: Duration

    public init(maxAttempts: Int = 3, baseDelay: Duration = .milliseconds(700), maxDelay: Duration = .seconds(6)) {
        self.maxAttempts = max(1, maxAttempts)
        self.baseDelay = baseDelay
        self.maxDelay = maxDelay
    }

    public static let none = RetryPolicy(maxAttempts: 1)

    /// 第 n 次重試前要等多久（指數退避＋抖動；有 Retry-After 時取兩者較大，不超過上限）。
    func delay(beforeRetry retry: Int, retryAfter: Duration?, jitter: Double) -> Duration {
        let exponential = baseDelay * Int(pow(2.0, Double(retry - 1)))
        let jittered = exponential * (0.8 + 0.4 * min(max(jitter, 0), 1))
        let wanted = max(jittered, retryAfter ?? .zero)
        return min(wanted, maxDelay)
    }
}

/// 呼叫原生管理入口 `ai-hub-ios`（POST JSON，帶使用者 access token＋publishable key）。
/// 沒設定後端或指到只給網頁用的 V1 時，不送出任何請求。
public struct HubAPIClient: HubAPI {
    let configuration: HubConfiguration
    let transport: any HTTPTransport
    let tokens: any AccessTokenProvider
    let retry: RetryPolicy
    let sleep: @Sendable (Duration) async throws -> Void
    let jitter: @Sendable () -> Double

    /// 回應上限：超過就不解析。
    static let maxResponseBytes = 8 * 1024 * 1024

    public init(
        configuration: HubConfiguration,
        transport: any HTTPTransport,
        tokens: any AccessTokenProvider,
        retry: RetryPolicy = RetryPolicy(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        jitter: @escaping @Sendable () -> Double = { Double.random(in: 0...1) }
    ) {
        self.configuration = configuration
        self.transport = transport
        self.tokens = tokens
        self.retry = retry
        self.sleep = sleep
        self.jitter = jitter
    }

    public func overview() async throws(HubAPIError) -> OverviewResponse {
        try await call(action: "overview", args: [:], as: OverviewResponse.self)
    }

    public func workspace(id: UUID, revision: Int?) async throws(HubAPIError) -> WorkspaceDetail {
        var args: [String: JSONValue] = ["workspace_id": .string(id.uuidString.lowercased())]
        if let revision {
            args["revision"] = .number(Double(revision))
        }
        return try await call(action: "workspace", args: args, as: WorkspaceDetail.self)
    }

    public func agents() async throws(HubAPIError) -> AgentsResponse {
        try await call(action: "agents", args: [:], as: AgentsResponse.self)
    }

    public func updateAgent(_ update: AgentUpdate) async throws(HubAPIError) -> AgentUpdateResult {
        if let issue = update.validationIssue() {
            throw .invalidInput(issue)
        }
        return try await call(action: "agent_update", args: update.arguments, as: AgentUpdateResult.self, isWrite: true)
    }

    // MARK: - 請求流程

    private struct Envelope: Encodable {
        var action: String
        var args: [String: JSONValue]
    }

    func endpointURL() throws(HubAPIError) -> URL {
        switch configuration.apiStatus {
        case .notConfigured: throw .notConfigured
        case .webOnlyEndpoint: throw .webOnlyEndpoint
        case .ready(let url): return url
        }
    }

    func makeRequest(url: URL, body: Data, accessToken: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(configuration.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// `isWrite`：寫入不自動重送（逾時、5xx 時伺服器可能已經套用）；只有 401 會在刷新 token 後重送一次，
    /// 因為 401 代表請求在驗證就被擋下、沒有執行。
    func call<Response: Decodable>(action: String, args: [String: JSONValue], as type: Response.Type, isWrite: Bool = false) async throws(HubAPIError) -> Response {
        let url = try endpointURL()
        let retry = isWrite ? RetryPolicy.none : self.retry
        let body: Data
        do {
            body = try JSONEncoder().encode(Envelope(action: action, args: args))
        } catch {
            throw .badRequest(serverMessage: nil)
        }

        var token = try await tokens.validAccessToken()
        var refreshedAfter401 = false
        var attempt = 1

        while true {
            try checkCancellation()
            let outcome = await send(makeRequest(url: url, body: body, accessToken: token))
            switch outcome {
            case .success(let data, let response):
                switch response.statusCode {
                case 200..<300:
                    // 寫入成功但沒有內容（204 之類）當成空物件。
                    let body = isWrite && data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) ? Data("{}".utf8) : data
                    return try decode(Response.self, from: body)
                case 401:
                    // 刷新 session 一次再重送；還是 401 就要重新登入。
                    guard !refreshedAfter401 else { throw .sessionExpired }
                    refreshedAfter401 = true
                    token = try await tokens.refreshAfterUnauthorized(rejectedToken: token)
                    continue
                case 400:
                    throw .badRequest(serverMessage: Self.serverMessage(in: data))
                case 403:
                    throw .forbidden(serverMessage: Self.serverMessage(in: data))
                case 404:
                    throw .endpointNotFound
                case 409:
                    throw .conflict(serverMessage: Self.serverMessage(in: data))
                case 413:
                    throw .badRequest(serverMessage: Self.serverMessage(in: data))
                case 429, 500...599:
                    let error: HubAPIError = response.statusCode == 429 ? .rateLimited : .server(status: response.statusCode)
                    guard attempt < retry.maxAttempts else { throw error }
                    try await wait(beforeRetry: attempt, retryAfter: Self.retryAfter(response))
                    attempt += 1
                    continue
                default:
                    throw .unexpectedStatus(response.statusCode)
                }
            case .transient(let error):
                guard attempt < retry.maxAttempts else { throw error }
                try await wait(beforeRetry: attempt, retryAfter: nil)
                attempt += 1
                continue
            case .failure(let error):
                throw error
            }
        }
    }

    private enum Outcome {
        case success(Data, HTTPURLResponse)
        case transient(HubAPIError)
        case failure(HubAPIError)
    }

    private func send(_ request: URLRequest) async -> Outcome {
        do {
            let (data, response) = try await transport.send(request)
            return .success(data, response)
        } catch let error as URLError {
            if error.code == .cancelled { return .failure(.cancelled) }
            let mapped = NetworkErrorMapper.map(error)
            return NetworkErrorMapper.isTransient(error) ? .transient(mapped) : .failure(mapped)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch {
            return .failure(.network(code: -1))
        }
    }

    private func checkCancellation() throws(HubAPIError) {
        if Task.isCancelled { throw .cancelled }
    }

    private func wait(beforeRetry retryNumber: Int, retryAfter: Duration?) async throws(HubAPIError) {
        let delay = retry.delay(beforeRetry: retryNumber, retryAfter: retryAfter, jitter: jitter())
        do {
            try await sleep(delay)
        } catch {
            throw .cancelled
        }
        try checkCancellation()
    }

    func decode<Response: Decodable>(_ type: Response.Type, from data: Data) throws(HubAPIError) -> Response {
        guard data.count <= Self.maxResponseBytes else { throw .responseTooLarge }
        let decoder = HubDate.makeDecoder()
        do {
            return try decoder.decode(Response.self, from: data)
        } catch let error as DecodingError {
            // 結果包在 {"data": {…}} 裡的情況：拆開再試一次（模型本身會擋掉不像回應的物件）。
            if let inner = Self.unwrappedData(data), let value = try? decoder.decode(Response.self, from: inner) {
                return value
            }
            throw .decoding(detail: Self.describe(error))
        } catch {
            throw .decoding(detail: "unknown")
        }
    }

    /// `{"data": {…}}` 的內層物件；不是這種形狀時回傳 nil。
    static func unwrappedData(_ data: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let inner = object["data"] as? [String: Any]
        else { return nil }
        return try? JSONSerialization.data(withJSONObject: inner)
    }

    /// 只描述欄位路徑，不帶任何資料內容。
    static func describe(_ error: DecodingError) -> String {
        func path(_ context: DecodingError.Context) -> String {
            let joined = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            return joined.isEmpty ? "(root)" : joined
        }
        switch error {
        case .keyNotFound(let key, let context): return "missing \(path(context)).\(key.stringValue)"
        case .typeMismatch(_, let context): return "type mismatch at \(path(context))"
        case .valueNotFound(_, let context): return "null at \(path(context))"
        case .dataCorrupted(let context): return "corrupted at \(path(context))"
        @unknown default: return "unknown"
        }
    }

    /// 伺服器錯誤物件 `{"error":"..."}` 的訊息（截短；不含 token）。
    static func serverMessage(in data: Data) -> String? {
        guard data.count < 64 * 1024,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = (object["error"] as? String) ?? (object["message"] as? String) ?? (object["msg"] as? String)
        else { return nil }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // 防止伺服器意外回傳 JWT 之類的字串被顯示出來。
        if trimmed.contains("eyJ") || trimmed.lowercased().contains("bearer ") { return nil }
        return String(trimmed.prefix(200))
    }

    static func retryAfter(_ response: HTTPURLResponse) -> Duration? {
        guard let raw = response.value(forHTTPHeaderField: "Retry-After"), let seconds = Double(raw), seconds >= 0 else { return nil }
        return .milliseconds(Int(min(seconds, 30) * 1000))
    }
}
