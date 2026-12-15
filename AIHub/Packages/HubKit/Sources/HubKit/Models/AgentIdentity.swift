import Foundation

/// Agent Registry：把後端的 Agent ID（含 OAuth client ID，例如 `dot_cloud_oauth_read`）對到產品品牌。
///
/// 規則（全 App 共用，設定、任務、動態、工作區、記憶、交接都用這一份）：
/// - 以完整 ID 解析，不用「名字裡有某個字」判斷：第一段（以 `_`、`-`、`.`、空白等分隔）必須正好是品牌，
///   其餘每一段都要是連線描述（oauth、read、cloud、cli、code…），否則就是不認得的 Agent，照原 ID 顯示。
///   所以 `dot_cloud_oauth_read` 是 Dot，`dotnet_helper`、`museum` 不是。
/// - Claude Chat／Claude Code／Duet 都顯示成同一個「Claude」，原本是哪個 client 另外放在 `client`（稽核用）；
///   底層 ID、權限、到期日都不合併，各自保留。
/// - Antigravity 只認完全相同的 `antigravity`（之前的決定，避免把 Gemini 系列的其他名字誤認）。
/// - 不認得的 Agent：有伺服器登記的名稱就用它，否則顯示原 ID；不會因為名字相似就併到別的品牌。
public struct AgentIdentity: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case dot, claude, chatgpt, codex, gemini, antigravity, muse, cue, user, unknown

        /// 品牌顯示名稱（user／unknown 沒有）。
        public var brandName: String? {
            switch self {
            case .dot: return "Dot"
            case .claude: return "Claude"
            case .chatgpt: return "ChatGPT"
            case .codex: return "Codex"
            case .gemini: return "Gemini"
            case .antigravity: return "Antigravity"
            case .muse: return "Muse"
            case .cue: return "Cue"
            case .user, .unknown: return nil
            }
        }

        public var isBrand: Bool { brandName != nil }
    }

    /// 原始 ID（去掉前後空白，大小寫保留）。
    public let raw: String
    public let kind: Kind
    /// 來源 client 或連線方式（稽核用的次要資訊），例如「Claude Code」「Duet」「雲端・OAuth・唯讀」。
    public let client: String?
    /// 伺服器登記的顯示名稱（只用在不認得的 Agent）。
    public let registeredName: String?

    public init(_ raw: String?, registeredName: String? = nil) {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.raw = trimmed
        let name = registeredName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.registeredName = (name?.isEmpty == false) ? name : nil
        let resolved = Self.resolve(trimmed)
        kind = resolved.kind
        client = resolved.client
    }

    /// 畫面上的名稱：品牌名稱；你自己是「你」；不認得的用登記名稱或原 ID。
    public var displayName: String {
        if let brand = kind.brandName { return brand }
        switch kind {
        case .user: return "你"
        default: return registeredName ?? (raw.isEmpty ? "未知" : raw)
        }
    }

    /// 名稱＋來源 client（例如「Claude・Claude Code」），給異動紀錄、交接詳情這類要稽核的地方。
    public var detailedName: String {
        guard let client else { return displayName }
        return "\(displayName)・\(client)"
    }

    public var isKnown: Bool { kind != .unknown }

    /// 同一個 Agent 的分組 key：品牌相同就是同一組（Claude 家族、dot／dot_cloud_oauth_read）；
    /// 不認得的用完整 ID（大小寫不分），所以重名不同 ID 不會被併在一起。
    public var canonicalKey: String {
        switch kind {
        case .unknown: return "id:\(raw.lowercased())"
        case .user: return "user"
        default: return kind.rawValue
        }
    }

    /// 原 ID 跟顯示名稱不一樣（要在詳細資訊列出原 ID 供除錯）。
    public var showsRawID: Bool {
        !raw.isEmpty && raw != displayName && kind != .user
    }

    // MARK: - 解析

    /// 品牌後面可以接的連線描述（其他字一律當成不認得）。
    static let qualifierLabels: [String: String] = [
        "oauth": "OAuth", "read": "唯讀", "readonly": "唯讀", "ro": "唯讀", "write": "可寫入", "rw": "可寫入",
        "cloud": "雲端", "mcp": "MCP", "connector": "連接器", "api": "API", "cli": "CLI",
        "code": "Code", "chat": "Chat", "app": "App", "desktop": "桌面版", "web": "網頁版",
        "mobile": "手機", "ios": "iOS", "android": "Android", "agent": "Agent", "bot": "Bot", "ai": "AI",
        "client": "Client", "assistant": "Assistant", "remote": "遠端", "local": "本機", "server": "Server",
    ]

    static func tokens(_ key: String) -> [String] {
        key.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
    }

    static func isQualifier(_ token: String) -> Bool {
        if qualifierLabels[token] != nil { return true }
        // 版本號：v2、2
        let digits = token.hasPrefix("v") ? token.dropFirst() : Substring(token)
        return !digits.isEmpty && digits.allSatisfy(\.isNumber)
    }

    static func resolve(_ trimmed: String) -> (kind: Kind, client: String?) {
        let key = trimmed.lowercased()
        guard !key.isEmpty else { return (.unknown, nil) }

        // 你自己（App 的使用者）。
        if ["user", "owner", "ios", "me"].contains(key) || key.hasPrefix("user:") { return (.user, nil) }
        // Antigravity：只認完全相同。
        if key == "antigravity" { return (.antigravity, nil) }
        // Claude 家族的簡寫。
        if key == "cc" || key == "claudecode" { return (.claude, "Claude Code") }

        let parts = tokens(key)
        guard let head = parts.first else { return (.unknown, nil) }
        let rest = Array(parts.dropFirst())
        guard rest.allSatisfy(isQualifier) else { return (.unknown, nil) }

        let kind: Kind
        switch head {
        case "claude", "duet": kind = .claude
        case "dot": kind = .dot
        case "chatgpt", "gpt": kind = .chatgpt
        case "codex": kind = .codex
        case "gemini": kind = .gemini
        case "muse": kind = .muse
        case "cue": kind = .cue
        default: return (.unknown, nil)
        }

        if kind == .claude {
            if head == "duet" { return (.claude, "Duet") }
            if rest.contains("code") || rest.contains("cli") { return (.claude, "Claude Code") }
            if rest.contains(where: { ["chat", "ai", "app", "web", "desktop", "mobile", "ios", "android"].contains($0) }) {
                return (.claude, "Claude Chat")
            }
        }
        let labels = rest.compactMap { qualifierLabels[$0] ?? ($0.allSatisfy(\.isNumber) || $0.hasPrefix("v") ? $0 : nil) }
        var unique: [String] = []
        for label in labels where !unique.contains(label) { unique.append(label) }
        return (kind, unique.isEmpty ? nil : unique.joined(separator: "・"))
    }
}

/// 一個品牌底下的多個連線（例如 Claude 的 claude／claude_code／duet）。
/// 用在 Agent 管理、Agent 看板：畫面上一列，展開才看到各個連線；權限、到期日、啟用狀態各自保留。
public struct AgentGroup<Member: Sendable & Hashable>: Sendable, Hashable, Identifiable {
    public var identity: AgentIdentity
    public var members: [Member]
    public var id: String { identity.canonicalKey }

    public init(identity: AgentIdentity, members: [Member]) {
        self.identity = identity
        self.members = members
    }

    /// 依品牌分組，保持第一次出現的順序。群組的 identity 用品牌本身的 ID（例如 `claude`），沒有就用最短的。
    public static func group(_ items: [Member], id: (Member) -> String) -> [AgentGroup<Member>] {
        var order: [String] = []
        var buckets: [String: [Member]] = [:]
        for item in items {
            let key = AgentIdentity(id(item)).canonicalKey
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(item)
        }
        return order.compactMap { key in
            guard let members = buckets[key], !members.isEmpty else { return nil }
            // 代表：ID 正好是品牌本身（例如 `claude`）優先，其次最短的。
            let ids = members.map(id)
            let primary = ids.first { $0.lowercased() == key } ?? ids.min { lhs, rhs in
                lhs.count != rhs.count ? lhs.count < rhs.count : lhs < rhs
            } ?? id(members[0])
            return AgentGroup(identity: AgentIdentity(primary), members: members)
        }
    }
}
