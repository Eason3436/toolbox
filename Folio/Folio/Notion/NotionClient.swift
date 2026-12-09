import Foundation

/// Notion API 錯誤。依種類決定要不要重試、要怎麼跟使用者說。
enum NotionError: Error, LocalizedError, Equatable {
    case missingToken
    case unauthorized
    case forbidden(String)
    case notFound
    case rateLimited
    case validation(String)
    case server(Int)
    case network(String)
    case decoding
    /// 寫入送出後沒收到回應（逾時、斷線、5xx）：Notion 可能已經套用，也可能沒有。要先查證再決定重不重送
    case uncertain

    var errorDescription: String? {
        switch self {
        case .missingToken: "還沒連接 Notion。"
        case .unauthorized: "Notion 金鑰無效或已撤銷，請到設定重新連接。"
        case .forbidden(let m): "沒有權限讀取這個項目（\(m)）。請在 Notion 把頁面分享給這個整合。"
        case .notFound: "找不到這個頁面，可能已刪除，或沒有分享給這個整合。"
        case .rateLimited: "Notion 暫時限制請求次數，稍後會自動重試。"
        case .validation(let m): "Notion 不接受這個請求：\(m)"
        case .server(let code): "Notion 伺服器暫時有問題（\(code)），稍後再試。"
        case .network: "目前連不上 Notion，先顯示本機資料。"
        case .decoding: "Notion 回傳的資料格式看不懂。"
        case .uncertain: "沒收到 Notion 的回應，會先確認修改有沒有送達再決定要不要重送。"
        }
    }

    /// 權限或金鑰問題：重試沒有意義
    var isPermanent: Bool {
        switch self {
        case .missingToken, .unauthorized, .forbidden, .notFound, .validation, .decoding: true
        default: false
        }
    }

    var isOffline: Bool { if case .network = self { return true }; return false }
}

/// 一頁清單結果（搜尋、子區塊、資料庫查詢都長這樣）
struct NotionListPage: Sendable {
    var results: [JSONValue]
    var nextCursor: String?
    var hasMore: Bool
    var complete: Bool
}

/// Notion REST API。用使用者自己建立的 Internal Integration Token，存在鑰匙圈。
///
/// - 每個請求間隔至少約 0.34 秒（Notion 一般方案約每秒 3 次）
/// - 429／529 照 Retry-After 等；GET 遇到 5xx 或斷線用退避重試；寫入不在這裡盲目重送
actor NotionClient {
    static let apiVersion = "2026-12-01"
    static let baseURL = URL(string: "https://api.notion.com/v1/")!

    private let token: String
    private let session: URLSession
    private var nextSlot = ContinuousClock.now
    private let spacing: Duration = .milliseconds(340)

    init(token: String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    static func stored() -> NotionClient? {
        guard let token = NotionCredentials.token else { return nil }
        return NotionClient(token: token)
    }

    // MARK: - 端點

    /// 檢查金鑰：回傳整合（bot）的名稱
    func me() async throws -> String {
        let json = try await request("GET", "users/me")
        return json["name"]?.string ?? json["bot"]?["workspace_name"]?.string ?? "Notion"
    }

    /// 工作區名稱（bot 使用者帶的 workspace_name）
    func workspaceName() async throws -> String? {
        let json = try await request("GET", "users/me")
        return json["bot"]?["workspace_name"]?.string
    }

    /// 搜尋整合看得到的頁面與資料來源，依最後編輯時間由新到舊
    func search(cursor: String?, pageSize: Int = 100) async throws -> NotionListPage {
        var body: [String: JSONValue] = [
            "page_size": .number(Double(pageSize)),
            "sort": .object(["timestamp": .string("last_edited_time"), "direction": .string("descending")]),
        ]
        if let cursor { body["start_cursor"] = .string(cursor) }
        return try list(await request("POST", "search", body: .object(body)))
    }

    func blockChildren(_ blockID: String, cursor: String?) async throws -> NotionListPage {
        var query = [URLQueryItem(name: "page_size", value: "100")]
        if let cursor { query.append(URLQueryItem(name: "start_cursor", value: cursor)) }
        return try list(await request("GET", "blocks/\(blockID)/children", query: query))
    }

    func block(_ blockID: String) async throws -> JSONValue {
        try await request("GET", "blocks/\(blockID)")
    }

    func page(_ pageID: String) async throws -> JSONValue {
        try await request("GET", "pages/\(pageID)")
    }

    func database(_ databaseID: String) async throws -> JSONValue {
        try await request("GET", "databases/\(databaseID)")
    }

    func dataSource(_ dataSourceID: String) async throws -> JSONValue {
        try await request("GET", "data_sources/\(dataSourceID)")
    }

    /// 查詢資料來源。2026-12-01 起只回傳標題屬性，其他屬性要用 filter_properties 指定（屬性 ID 已經是 URL 編碼過的）
    func queryDataSource(_ dataSourceID: String, propertyIDs: [String], cursor: String?, pageSize: Int = 100) async throws -> NotionListPage {
        var body: [String: JSONValue] = [
            "page_size": .number(Double(pageSize)),
            "sorts": .array([.object(["timestamp": .string("last_edited_time"), "direction": .string("descending")])]),
        ]
        if let cursor { body["start_cursor"] = .string(cursor) }
        // 屬性 ID 已經是 URL 編碼過的；先解開再用安全的字元集重新編碼，避免 URLComponents 遇到不合法字元
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+;")
        let encodedQuery = propertyIDs.compactMap { id -> URLQueryItem? in
            let raw = id.removingPercentEncoding ?? id
            guard let value = raw.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            return URLQueryItem(name: "filter_properties", value: value)
        }
        return try list(await request("POST", "data_sources/\(dataSourceID)/query", encodedQuery: encodedQuery, body: .object(body)))
    }

    // MARK: - 寫入

    /// 只更新區塊的內容（rich_text、checked）。沒有送的欄位（顏色、圖示、子區塊）Notion 不會動
    func updateBlock(_ blockID: String, body: JSONValue) async throws -> JSONValue {
        try await request("PATCH", "blocks/\(blockID)", body: body)
    }

    /// 在 parent 底下新增區塊。after 是同一層的前一個區塊；nil 代表放到最後，atStart 放到最前面
    func appendChildren(_ parentID: String, children: [JSONValue], after: String?, atStart: Bool = false) async throws -> [JSONValue] {
        var body: [String: JSONValue] = ["children": .array(children)]
        if atStart {
            body["position"] = .object(["type": .string("start")])
        } else if let after {
            body["position"] = .object(["type": .string("after_block"), "after_block": .object(["id": .string(after)])])
        }
        let json = try await request("PATCH", "blocks/\(parentID)/children", body: .object(body))
        return json["results"]?.array ?? []
    }

    /// 刪除＝移到垃圾桶（Notion 仍可復原）
    func trashBlock(_ blockID: String) async throws -> JSONValue {
        try await request("DELETE", "blocks/\(blockID)")
    }

    func restoreBlock(_ blockID: String) async throws -> JSONValue {
        try await request("PATCH", "blocks/\(blockID)", body: .object(["in_trash": .bool(false)]))
    }

    func updatePage(_ pageID: String, properties: JSONValue) async throws -> JSONValue {
        try await request("PATCH", "pages/\(pageID)", body: .object(["properties": properties]))
    }

    func createPage(_ body: JSONValue) async throws -> JSONValue {
        try await request("POST", "pages", body: body)
    }

    // MARK: - 請求

    private func list(_ json: JSONValue) throws -> NotionListPage {
        guard let results = json["results"]?.array else { throw NotionError.decoding }
        return NotionListPage(
            results: results,
            nextCursor: json["next_cursor"]?.string,
            hasMore: json["has_more"]?.bool ?? false,
            complete: json["request_status"]?["type"]?.string != "incomplete"
        )
    }

    private func waitForSlot() async {
        let now = ContinuousClock.now
        let slot = max(now, nextSlot)
        nextSlot = slot + spacing
        if slot > now { try? await Task.sleep(until: slot, clock: .continuous) }
    }

    private func pushBack(seconds: Double) {
        let until = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
        if until > nextSlot { nextSlot = until }
    }

    func request(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        encodedQuery: [URLQueryItem] = [],
        body: JSONValue? = nil
    ) async throws -> JSONValue {
        var components = URLComponents(url: Self.baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        if !encodedQuery.isEmpty {
            components.percentEncodedQueryItems = (components.percentEncodedQueryItems ?? []) + encodedQuery
        }
        guard let url = components.url else { throw NotionError.validation("網址錯誤") }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body.encoded()
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let idempotent = method == "GET"
        var attempt = 0
        while true {
            try Task.checkCancellation()
            await waitForSlot()
            attempt += 1
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch let error as URLError {
                if error.code == .cancelled { throw CancellationError() }
                if idempotent, attempt < 3 {
                    try await Task.sleep(for: .seconds(Double(attempt) * 1.5))
                    continue
                }
                // 寫入：確定沒送出去（沒網路、找不到主機）才算離線；送出後才斷的，結果不確定
                if !idempotent, !Self.neverSent(error.code) { throw NotionError.uncertain }
                throw NotionError.network(error.code.rawValue.description)
            }
            guard let http = response as? HTTPURLResponse else { throw NotionError.decoding }

            switch http.statusCode {
            case 200..<300:
                guard let json = JSONValue.decode(data) else { throw NotionError.decoding }
                return json
            case 429, 529, 409:
                // 409 是 Notion 的交易衝突：請求沒有被套用，可以安全重試
                guard attempt < 5 else { throw http.statusCode == 409 ? NotionError.server(409) : NotionError.rateLimited }
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? Double(attempt * 2)
                pushBack(seconds: min(retryAfter, 120))
                appLog.info("Notion 限流，\(retryAfter, privacy: .public) 秒後重試")
                continue
            case 500...599:
                if idempotent, attempt < 3 {
                    try await Task.sleep(for: .seconds(Double(attempt) * 2))
                    continue
                }
                // 寫入遇到 5xx 可能已經寫進去了，不盲目重送
                if !idempotent { throw NotionError.uncertain }
                throw NotionError.server(http.statusCode)
            default:
                let error = JSONValue.decode(data)
                let code = error?["code"]?.string ?? ""
                let message = error?["message"]?.string ?? ""
                switch (http.statusCode, code) {
                case (401, _): throw NotionError.unauthorized
                case (403, _): throw NotionError.forbidden(code)
                case (404, _): throw NotionError.notFound
                default: throw NotionError.validation(message.isEmpty ? "\(http.statusCode)" : message)
                }
            }
        }
    }

    /// 這些錯誤代表請求根本沒離開手機
    private static func neverSent(_ code: URLError.Code) -> Bool {
        switch code {
        case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
             .internationalRoamingOff, .dataNotAllowed, .callIsActive, .secureConnectionFailed,
             .appTransportSecurityRequiresSecureConnection:
            true
        default:
            false
        }
    }
}

/// Notion 金鑰（Internal Integration Token）只存在鑰匙圈
enum NotionCredentials {
    private static let account = "notion-token"

    static var token: String? { Keychain.string(account) }
    static var isConnected: Bool { token != nil }

    static func save(_ token: String) { Keychain.set(token, for: account) }
    static func clear() { Keychain.set(nil, for: account) }
}
