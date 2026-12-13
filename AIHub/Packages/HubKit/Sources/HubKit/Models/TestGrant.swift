import Foundation

/// 限時、限指定測試工作區的授權（`ai_hub.claude_test_workspace_grants`）。
/// 不是正式的私人工作區 ACL；`revision` 是授權基準，不代表整個工作區所有版本都可讀寫。
public struct TestGrant: Decodable, Sendable, Equatable, Hashable, Identifiable {
    public var agent: String
    public var title: String
    public var revision: Int?
    public var expiresAt: Date?
    public var active: Bool

    public var id: String { "\(agent)|\(title)|\(revision.map(String.init) ?? "-")|\(expiresAt?.timeIntervalSince1970 ?? 0)" }

    enum CodingKeys: String, CodingKey {
        case agent, title, revision, active
        case expiresAt = "expires_at"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        agent = container.lossyString(forKey: .agent) ?? ""
        title = container.lossyString(forKey: .title) ?? ""
        revision = container.lossyInt(forKey: .revision)
        expiresAt = container.lossyDate(forKey: .expiresAt)
        active = container.lossyBool(forKey: .active) ?? false
    }

    public init(agent: String, title: String, revision: Int?, expiresAt: Date?, active: Bool) {
        self.agent = agent
        self.title = title
        self.revision = revision
        self.expiresAt = expiresAt
        self.active = active
    }

    /// 伺服器標示有效、而且還沒過期才算有效；任一條件不成立都顯示為無效。
    public func isEffective(at now: Date) -> Bool {
        guard active, let expiresAt else { return false }
        return expiresAt > now
    }
}
