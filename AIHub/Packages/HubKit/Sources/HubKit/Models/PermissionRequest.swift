import Foundation

/// Agent 的核准要求（Permission Request）。只顯示伺服器真的回傳的要求。
/// ai-hub-ios 目前沒有「核准／拒絕」的 API：App 只能看，不能在本機假裝核准，也不會因此放寬任何權限。
public struct PermissionRequest: Sendable, Hashable, Identifiable {
    public enum Risk: Sendable, Hashable {
        case safe, risky, destructive
        case unknown(String?)

        init(raw: String?) {
            switch raw?.lowercased().replacingOccurrences(of: "-", with: "_") {
            case "safe", "low", "read", "read_only", "readonly": self = .safe
            case "risky", "medium", "moderate", "write", "elevated": self = .risky
            case "destructive", "high", "critical", "dangerous", "delete": self = .destructive
            case let value: self = .unknown(value)
            }
        }

        public var label: String {
            switch self {
            case .safe: return "低風險"
            case .risky: return "有風險"
            case .destructive: return "破壞性"
            case .unknown(let raw): return raw.map { "風險：\($0)" } ?? "未標示風險"
            }
        }

        public var systemImage: String {
            switch self {
            case .safe: return "checkmark.shield"
            case .risky: return "exclamationmark.shield"
            case .destructive: return "xmark.shield"
            case .unknown: return "shield"
            }
        }
    }

    public enum Scope: Sendable, Hashable {
        case once, timed, always
        case unknown(String)

        init?(raw: String?) {
            guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            switch raw.lowercased() {
            case "once", "single", "one_time", "one-time": self = .once
            case "timed", "temporary", "session", "time_limited", "for_duration": self = .timed
            case "always", "permanent", "persistent", "forever": self = .always
            default: self = .unknown(raw)
            }
        }

        public var label: String {
            switch self {
            case .once: return "只這一次"
            case .timed: return "限時"
            case .always: return "永久"
            case .unknown(let raw): return raw
            }
        }
    }

    public enum State: Sendable, Hashable {
        case pending, approved, denied, expired, revoked
        case unknown(String)

        init(raw: String?) {
            switch raw?.lowercased() {
            case nil, "", "pending", "open", "requested", "awaiting", "awaiting_approval": self = .pending
            case "approved", "granted", "allowed", "accepted": self = .approved
            case "denied", "rejected", "declined": self = .denied
            case "expired", "timed_out": self = .expired
            case "revoked", "cancelled", "canceled", "withdrawn": self = .revoked
            case let value?: self = .unknown(value)
            }
        }

        public var label: String {
            switch self {
            case .pending: return "等待核准"
            case .approved: return "已核准"
            case .denied: return "已拒絕"
            case .expired: return "已過期"
            case .revoked: return "已撤回"
            case .unknown(let raw): return raw
            }
        }

        public var isPending: Bool {
            if case .pending = self { return true }
            return false
        }
    }

    public var id: String
    public var agent: String?
    /// 要做什麼（例如 save_memory）。
    public var action: String
    /// 對什麼做（記憶、工作區、檔案…）。
    public var target: String?
    public var reason: String?
    /// 預覽（要寫入的內容、指令…）。
    public var preview: String?
    public var risk: Risk
    public var scope: Scope?
    public var state: State
    public var requestedAt: Date?
    public var expiresAt: Date?

    public init(id: String, agent: String?, action: String, target: String? = nil, reason: String? = nil, preview: String? = nil,
                risk: Risk = .unknown(nil), scope: Scope? = nil, state: State = .pending, requestedAt: Date? = nil, expiresAt: Date? = nil) {
        self.id = id
        self.agent = agent
        self.action = action
        self.target = target
        self.reason = reason
        self.preview = preview
        self.risk = risk
        self.scope = scope
        self.state = state
        self.requestedAt = requestedAt
        self.expiresAt = expiresAt
    }

    init?(reader: JSONReader, index: Int) {
        guard let action = reader.string("action", "capability", "permission", "operation", "tool", "request", "title") else { return nil }
        id = reader.string("id", "request_id", "approval_id") ?? "request-\(index)"
        agent = reader.string("agent", "agent_id", "requested_by", "requester", "actor")
        self.action = action
        target = reader.string("target", "resource", "target_title", "object", "scope_target")
            ?? reader.reader("target", "resource").flatMap { $0.string("title", "name", "id", "key") }
        reason = reader.string("reason", "justification", "why", "message", "description")
        preview = reader.string("preview", "diff", "payload_preview", "command", "content")
        risk = Risk(raw: reader.string("risk", "risk_level", "severity"))
        scope = Scope(raw: reader.string("scope", "grant_scope", "duration_scope", "requested_scope"))
        state = State(raw: reader.string("status", "state", "decision"))
        requestedAt = reader.date("requested_at", "created_at", "at")
        expiresAt = reader.date("expires_at", "expiry", "valid_until")
    }

    /// 從回應的根物件讀核准要求。欄位不存在時回傳 nil（伺服器沒提供這項功能），
    /// 跟「有這個欄位但沒有要求」（空陣列）分開。
    static func list(from root: JSONReader) -> (requests: [PermissionRequest], skipped: Int)? {
        guard let items = root.array("permission_requests", "approval_requests", "pending_approvals", "approvals") else { return nil }
        var requests: [PermissionRequest] = []
        var skipped = 0
        var seen = Set<String>()
        for (index, item) in items.enumerated() {
            if let request = JSONReader(item).flatMap({ PermissionRequest(reader: $0, index: index) }) {
                if seen.insert(request.id).inserted { requests.append(request) }
            } else {
                skipped += 1
            }
        }
        return (requests, skipped)
    }

    public func isExpired(at now: Date) -> Bool {
        if case .expired = state { return true }
        guard let expiresAt else { return false }
        return expiresAt <= now
    }
}
