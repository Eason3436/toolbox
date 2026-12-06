import Foundation

// MARK: - Claude API

/// 用 Claude（Anthropic API）整理筆記、摘要、追問。只送逐字稿文字，不送錄音檔。
/// Swift 沒有官方 SDK，所以直接打 Messages API（串流，長筆記才不會逾時）。
enum ClaudeError: LocalizedError {
    case badKey
    case quota
    case overloaded
    case refused
    case truncated
    case server(Int, String)
    case empty

    var errorDescription: String? {
        switch self {
        case .badKey: "Claude API Key 無效，請到設定重新貼上。"
        case .quota: "Claude 用量或額度到上限（每分鐘限制或帳戶餘額不足），稍後再試。"
        case .overloaded: "Claude 伺服器現在太忙，稍後會自動再試。"
        case .refused: "Claude 拒絕處理這段內容。"
        case .truncated: "內容太長，Claude 的回覆被截斷了。"
        case .server(let code, let message): "Claude 錯誤 \(code)：\(message)"
        case .empty: "Claude 沒有回傳內容。"
        }
    }
}

enum ClaudeClient {
    /// 使用者指定用 Sonnet
    static let model = "claude-sonnet-5-5"
    static let displayName = "Claude Sonnet 5.5"
    /// 簡單的摘要用 Haiku（使用者指定）
    static let lightModel = "claude-haiku-5-5"

    /// 思考深度：越低越省 tokens
    enum Effort: String, Sendable {
        case low, medium, high
    }

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        // 串流時是「兩段資料之間」的等待上限；整份筆記最多給 20 分鐘
        config.timeoutIntervalForRequest = 300
        config.timeoutIntervalForResource = 1_200
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    /// 產生純文字回應。伺服器忙（429／529／5xx）會稍等重試。
    /// outputSchema：JSON Schema（字串）。有給就用結構化輸出，回傳的文字保證是符合格式的 JSON。
    static func generate(system: String, prompt: String, maxTokens: Int = 8_000, effort: Effort = .low, model: String = ClaudeClient.model,
                         outputSchema: String? = nil, apiKey: String = AIConfig.claudeKey) async throws -> String {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            do {
                return try await generateOnce(system: system, prompt: prompt, maxTokens: maxTokens, effort: effort, model: model, outputSchema: outputSchema, apiKey: apiKey)
            } catch ClaudeError.overloaded where attempt < 2 {
                attempt += 1
                try await Task.sleep(for: .seconds(attempt == 1 ? 5 : 20))
            } catch ClaudeError.quota where attempt < 1 {
                attempt += 1
                try await Task.sleep(for: .seconds(20))
            }
        }
    }

    private static func generateOnce(system: String, prompt: String, maxTokens: Int, effort: Effort, model: String, outputSchema: String? = nil, apiKey: String) async throws -> String {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "stream": true,
            "system": system,
            "messages": [["role": "user", "content": prompt]],
            "output_config": ["effort": effort.rawValue],
        ]
        if let outputSchema, let data = outputSchema.data(using: .utf8),
           let schema = try? JSONSerialization.jsonObject(with: data) {
            body["output_config"] = ["effort": effort.rawValue, "format": ["type": "json_schema", "schema": schema]]
        }
        // Sonnet 被安全分類器誤擋時，伺服器自動換模型重跑（Haiku 沒有這個功能）
        if model != lightModel {
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            body["fallbacks"] = "default"
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var raw = Data()
            for try await byte in bytes {
                raw.append(byte)
                if raw.count > 8_192 { break }
            }
            throw mapError(status: status, data: raw)
        }

        var text = ""
        var stopReason: String?
        var inputTokens = 0
        var outputTokens = 0
        var cacheRead = 0
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let data = payload.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = event["type"] as? String else { continue }
            switch type {
            case "message_start":
                let usage = (event["message"] as? [String: Any])?["usage"] as? [String: Any]
                inputTokens = usage?["input_tokens"] as? Int ?? 0
                cacheRead = usage?["cache_read_input_tokens"] as? Int ?? 0
            case "content_block_delta":
                // 只要正文；思考內容不顯示也不存
                if let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                   let piece = delta["text"] as? String {
                    text += piece
                }
            case "message_delta":
                if let delta = event["delta"] as? [String: Any], let reason = delta["stop_reason"] as? String {
                    stopReason = reason
                }
                if let usage = event["usage"] as? [String: Any], let out = usage["output_tokens"] as? Int {
                    outputTokens = out
                }
            case "error":
                let error = event["error"] as? [String: Any]
                let kind = error?["type"] as? String ?? ""
                if kind == "overloaded_error" { throw ClaudeError.overloaded }
                if kind == "rate_limit_error" { throw ClaudeError.quota }
                throw ClaudeError.server(0, error?["message"] as? String ?? kind)
            default:
                break
            }
        }

        ClaudeUsage.add(input: inputTokens + cacheRead, output: outputTokens, model: model)
        if stopReason == "refusal" { throw ClaudeError.refused }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { throw stopReason == "max_tokens" ? ClaudeError.truncated : ClaudeError.empty }
        if stopReason == "max_tokens" { throw ClaudeError.truncated }
        return trimmed
    }

    private static func mapError(status: Int, data: Data) -> ClaudeError {
        var message = String(data: data.prefix(300), encoding: .utf8) ?? ""
        var kind = ""
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = json["error"] as? [String: Any] {
            message = error["message"] as? String ?? message
            kind = error["type"] as? String ?? ""
        }
        switch status {
        case 401, 403: return .badKey
        case 429: return .quota
        case 529, 500, 502, 503, 504: return .overloaded
        case 400 where kind == "invalid_request_error" && message.localizedCaseInsensitiveContains("credit"): return .quota
        default: return .server(status, message)
        }
    }

    /// 測試 Key：送一個很短的請求
    static func test(apiKey: String) async throws -> String {
        try await generateOnce(system: "只回答「OK」。", prompt: "測試", maxTokens: 1_000, effort: .low, model: model, apiKey: apiKey)
    }
}

/// Claude 用量累計（設定頁顯示，讓使用者知道花了多少）
enum ClaudeUsage {
    private static let defaults = UserDefaults.standard
    private static let lock = NSLock()

    /// 每百萬 tokens 的價格（美元）：Sonnet 5.5 輸入 $2／輸出 $10，Haiku 5.5 輸入 $0.10／輸出 $0.50
    private static func price(_ model: String) -> (input: Double, output: Double) {
        model == ClaudeClient.lightModel ? (0.10, 0.50) : (2, 10)
    }

    static func add(input: Int, output: Int, model: String) {
        lock.lock(); defer { lock.unlock() }
        if defaults.object(forKey: "claudeUsageSince") == nil { defaults.set(Date.now, forKey: "claudeUsageSince") }
        defaults.set(defaults.integer(forKey: "claudeUsageInput") + input, forKey: "claudeUsageInput")
        defaults.set(defaults.integer(forKey: "claudeUsageOutput") + output, forKey: "claudeUsageOutput")
        defaults.set(defaults.integer(forKey: "claudeUsageRequests") + 1, forKey: "claudeUsageRequests")
        let p = price(model)
        let cost = Double(input) * p.input / 1_000_000 + Double(output) * p.output / 1_000_000
        defaults.set(defaults.double(forKey: "claudeUsageCost") + cost, forKey: "claudeUsageCost")
    }

    static var input: Int { defaults.integer(forKey: "claudeUsageInput") }
    static var output: Int { defaults.integer(forKey: "claudeUsageOutput") }
    static var requests: Int { defaults.integer(forKey: "claudeUsageRequests") }
    static var since: Date? { defaults.object(forKey: "claudeUsageSince") as? Date }

    /// 約略花費（美元），依每次用的模型計價
    static var estimatedCost: Double { defaults.double(forKey: "claudeUsageCost") }

    static func reset() {
        for key in ["claudeUsageInput", "claudeUsageOutput", "claudeUsageRequests", "claudeUsageSince", "claudeUsageCost"] {
            defaults.removeObject(forKey: key)
        }
    }
}
