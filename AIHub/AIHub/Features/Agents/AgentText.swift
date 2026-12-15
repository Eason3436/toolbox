import SwiftUI
import HubKit

/// Agent 管理畫面共用的文字：狀態、權限模式、期限、異動紀錄的欄位與值。
enum AgentText {
    static func status(_ enabled: Bool?) -> String {
        switch enabled {
        case true?: return "已啟用"
        case false?: return "已暫停"
        case nil: return "狀態未知"
        }
    }

    static func statusImage(_ enabled: Bool?) -> String {
        switch enabled {
        case true?: return "checkmark.circle"
        case false?: return "pause.circle"
        case nil: return "questionmark.circle"
        }
    }

    static func statusTint(_ enabled: Bool?) -> Color {
        enabled == true ? .green : .secondary
    }

    /// 權限模式名稱：伺服器清單裡有自己的名稱就用（文件的四種仍用中文）。
    static func profile(_ id: String?, in response: AgentsResponse?) -> String {
        if let id, let profile = response?.profile(id: id) { return profile.label }
        return AgentProfile.label(for: id)
    }

    // MARK: - 期限

    enum ExpiryTone { case normal, soon, expired, none }

    /// 7 天內到期算「快到期」。
    static let soonInterval: TimeInterval = 7 * 24 * 3600

    static func expiryTone(_ date: Date?, now: Date = .now) -> ExpiryTone {
        guard let date else { return .none }
        if date <= now { return .expired }
        if date.timeIntervalSince(now) <= soonInterval { return .soon }
        return .normal
    }

    static func expiryTint(_ tone: ExpiryTone) -> Color {
        switch tone {
        case .expired: return .red
        case .soon: return .orange
        case .normal, .none: return .secondary
        }
    }

    /// 列表用的短字：「3 天後到期」「已過期」「沒有期限」。
    static func expiryShort(_ date: Date?, now: Date = .now) -> String {
        guard let date else { return "沒有到期時間" }
        if date <= now { return "已過期" }
        return "\(HubTime.countdown(date, now: now))到期"
    }

    /// 詳細頁用：完整時間（台北時間）。
    static func expiryFull(_ date: Date?, now: Date = .now) -> String {
        guard let date else { return "沒有到期時間" }
        let when = HubTime.taipeiDateTime(date)
        return date <= now ? "\(when)（已過期）" : when
    }

    // MARK: - 變更

    static func title(_ change: AgentDraftChange) -> String {
        switch change {
        case .profile: return "權限模式"
        case .enabled: return "狀態"
        case .renew: return "期限"
        }
    }

    static func detail(_ change: AgentDraftChange, in response: AgentsResponse?) -> String {
        switch change {
        case .profile(let from, let to):
            return "\(profile(from, in: response)) → \(profile(to, in: response))"
        case .enabled(let from, let to):
            return "\(from.map { $0 ? "啟用" : "暫停" } ?? "未知") → \(to ? "啟用" : "暫停")"
        case .renew(let days):
            return "延長 \(days) 天"
        }
    }

    static func line(_ change: AgentDraftChange, in response: AgentsResponse?) -> String {
        "\(title(change))：\(detail(change, in: response))"
    }

    // MARK: - 異動紀錄

    static func action(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "異動" }
        switch raw.lowercased() {
        case "agent_update", "update", "updated", "config_update", "agent.update": return "更新設定"
        case "enable", "enabled", "resume", "resumed": return "啟用"
        case "disable", "disabled", "pause", "paused", "suspend", "suspended": return "暫停"
        case "renew", "renewed", "extend", "extended": return "延長期限"
        case "profile_change", "set_profile", "profile": return "變更權限模式"
        case "create", "created", "register", "registered": return "建立"
        case "revoke", "revoked": return "撤銷"
        case "bind", "binding", "bound": return "綁定"
        default: return raw
        }
    }

    static func field(_ key: String) -> String {
        switch key {
        case "enabled": return "狀態"
        case "profile": return "權限模式"
        case "renew_days": return "延長期限"
        case "expires_at": return "到期時間"
        case "config_version": return "設定版本"
        case "binding_enabled": return "綁定"
        case "credential_type": return "憑證類型"
        case "capabilities": return "Capabilities"
        default: return key
        }
    }

    static func value(_ value: JSONValue?, field: String, in response: AgentsResponse?) -> String {
        guard let value, !value.isNull else { return "（空白）" }
        switch field {
        case "enabled":
            if let bool = value.boolValue { return bool ? "啟用" : "暫停" }
        case "binding_enabled":
            if let bool = value.boolValue { return bool ? "開啟" : "關閉" }
        case "profile":
            if let id = value.stringValue { return profile(id, in: response) }
        case "renew_days":
            if let days = value.intValue { return "\(days) 天" }
        case "expires_at":
            if let raw = value.stringValue, let date = HubDate.parse(raw) { return HubTime.taipeiDateTime(date) }
        case "credential_type":
            if let raw = value.stringValue { return AgentCredential.label(for: raw) }
        default:
            break
        }
        let text = value.displayText
        return text.count > 200 ? String(text.prefix(200)) + "…" : text
    }

    static func change(_ change: AgentAuditEntry.Change, in response: AgentsResponse?) -> String {
        let label = field(change.field)
        let after = value(change.after, field: change.field, in: response)
        guard let before = change.before else { return "\(label)：\(after)" }
        return "\(label)：\(value(before, field: change.field, in: response)) → \(after)"
    }

    /// 操作者：自己的帳號顯示「你」，email 遮住大部分，UUID 只留前 8 碼。
    static func actor(_ raw: String?, account: AccountSummary?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if let account {
            if let email = account.email, raw.caseInsensitiveCompare(email) == .orderedSame { return "你" }
            if raw.caseInsensitiveCompare(account.userID.uuidString) == .orderedSame { return "你" }
        }
        if raw.contains("@") { return Redaction.maskedEmail(raw) }
        if UUID(uuidString: raw) != nil { return String(raw.lowercased().prefix(8)) }
        let identity = AgentIdentity(raw)
        return identity.isKnown ? identity.displayName : raw
    }
}
