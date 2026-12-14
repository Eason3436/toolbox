import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 使用者在 App 裡輸入的後端設定（專案網址＋publishable key）。
/// 兩者都不是管理憑證；App 存在 Keychain，不放 UserDefaults，也不進 repo。
public struct BackendInput: Sendable, Equatable, Codable {
    public var host: String
    public var publishableKey: String

    public init(host: String, publishableKey: String) {
        self.host = host
        self.publishableKey = publishableKey
    }

    public var projectURL: URL? { URL(string: "https://\(host)") }

    public func configuration(nativeFunctionName: String?) -> HubConfiguration {
        HubConfiguration(host: host, publishableKey: publishableKey, nativeFunctionName: nativeFunctionName)
    }

    /// 檢查輸入。網址可以是 `xxxx.supabase.co`、`https://xxxx.supabase.co/…`，
    /// 也接受 Supabase 後台的專案網址（`supabase.com/dashboard/project/<ref>`），會換成 `<ref>.supabase.co`。
    public static func parse(url rawURL: String, key rawKey: String) throws(BackendInputError) -> BackendInput {
        let urlText = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !urlText.isEmpty else { throw .missingURL }
        let lowered = urlText.lowercased()
        if lowered.hasPrefix("http://") { throw .insecureURL }

        var rest = urlText
        if lowered.hasPrefix("https://") { rest = String(urlText.dropFirst("https://".count)) }
        let pieces = rest.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard var host = pieces.first?.lowercased() else { throw .invalidURL }
        if let colon = host.firstIndex(of: ":") { host = String(host[..<colon]) }

        if host == "supabase.com" || host == "app.supabase.com" || host.hasSuffix(".supabase.com") {
            // 後台網址：找 project/<ref>
            guard let index = pieces.firstIndex(of: "project"), pieces.indices.contains(index + 1) else {
                throw .dashboardURL
            }
            let ref = pieces[index + 1].lowercased()
            guard !ref.isEmpty, ref.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { throw .dashboardURL }
            host = "\(ref).supabase.co"
        }

        let allowed = host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
        guard allowed, host.contains("."), !host.hasPrefix("."), !host.hasSuffix("."),
              host != "localhost", !host.hasPrefix("127.")
        else { throw .invalidURL }

        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw .missingKey }
        guard !key.contains(where: { $0.isWhitespace }) else { throw .keyHasSpaces }
        let input = BackendInput(host: host, publishableKey: key)
        if input.configuration(nativeFunctionName: nil).looksLikeSecretKey { throw .secretKey }
        return input
    }
}

public enum BackendInputError: Error, Sendable, Equatable {
    case missingURL
    case insecureURL
    case invalidURL
    case dashboardURL
    case missingKey
    case keyHasSpaces
    case secretKey

    public var message: String {
        switch self {
        case .missingURL: return "請輸入專案網址。"
        case .insecureURL: return "網址要用 https。"
        case .invalidURL: return "看不懂這個網址。請貼上 Project URL，例如 https://xxxx.supabase.co。"
        case .dashboardURL: return "這是 Supabase 後台的網址。請貼上 Project URL（https://xxxx.supabase.co），或後台專案頁的網址。"
        case .missingKey: return "請輸入 publishable key。"
        case .keyHasSpaces: return "key 中間有空白或換行，可能沒有複製完整。"
        case .secretKey: return "這是管理用的 secret key，不能放在 App 裡。請改用 publishable key（sb_publishable_…）或 anon key。"
        }
    }
}

/// Supabase Auth 公開的設定（`GET /auth/v1/settings`）：用來確認網址和 key 對不對、有沒有開 email 登入。
public struct AuthServerSettings: Sendable, Equatable {
    public var emailEnabled: Bool
    /// 其他已開啟的登入方式（google、apple…），不含 email。
    public var otherProviders: [String]

    public init(emailEnabled: Bool, otherProviders: [String]) {
        self.emailEnabled = emailEnabled
        self.otherProviders = otherProviders
    }
}

public enum BackendCheckResult: Sendable, Equatable {
    case ok(AuthServerSettings)
    case invalidKey
    case notSupabase
    case offline
    case timedOut
    case rateLimited
    case server(status: Int)
    case network(code: Int)

    public var message: String {
        switch self {
        case .ok(let settings):
            return settings.emailEnabled ? "連線成功，這個專案有開 email＋密碼登入。" : "連線成功，但這個專案沒有開 email＋密碼登入。"
        case .invalidKey: return "專案拒絕這個 key。請確認貼的是同一個專案的 publishable key。"
        case .notSupabase: return "這個網址不像 Supabase 專案。請確認是 Project URL。"
        case .offline: return "目前離線，連上網路再試。"
        case .timedOut: return "連線逾時，請再試一次。"
        case .rateLimited: return "請求太頻繁，稍後再試。"
        case .server(let status): return "伺服器暫時無法回應（HTTP \(status)）。"
        case .network(let code): return "連不到這個網址（\(code)）。請確認網址正確。"
        }
    }
}

/// 儲存設定前先確認網址和 key：只讀 Auth 的公開設定，不登入、不讀任何資料。
public struct BackendProbe: Sendable {
    let transport: any HTTPTransport

    public init(transport: any HTTPTransport) {
        self.transport = transport
    }

    public func check(_ input: BackendInput) async -> BackendCheckResult {
        guard let base = input.projectURL else { return .notSupabase }
        var request = URLRequest(url: base.appendingPathComponent("auth/v1/settings"))
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue(input.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as URLError {
            switch NetworkErrorMapper.map(error) {
            case .offline: return .offline
            case .timedOut: return .timedOut
            default: return .network(code: error.code.rawValue)
            }
        } catch {
            return .network(code: -1)
        }

        switch response.statusCode {
        case 200:
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let external = object["external"] as? [String: Any]
            else { return .notSupabase }
            let enabled = external.compactMap { key, value in (value as? Bool) == true ? key : nil }
            return .ok(AuthServerSettings(
                emailEnabled: (external["email"] as? Bool) == true,
                otherProviders: enabled.filter { $0 != "email" }.sorted()
            ))
        case 401, 403: return .invalidKey
        case 404: return .notSupabase
        case 429: return .rateLimited
        case 500...599: return .server(status: response.statusCode)
        default: return .notSupabase
        }
    }
}
