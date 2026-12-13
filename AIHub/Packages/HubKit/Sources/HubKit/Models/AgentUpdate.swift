import Foundation

/// `{"action":"agent_update","args":{…}}` 的參數。
/// `expected_config_version` 一定帶查詢時拿到的版本：伺服器版本不同就回 409，App 重新讀取、不覆蓋。
public struct AgentUpdate: Sendable, Equatable {
    public var agentID: String
    public var enabled: Bool
    public var profile: String
    public var expectedConfigVersion: JSONValue
    /// 只有使用者主動調整期限才有值（1–90 天）。
    public var renewDays: Int?

    /// API 允許的範圍。實際上限另外看伺服器的 `max_renew_days`。
    public static let renewDaysLimit = 1...90

    public init(agentID: String, enabled: Bool, profile: String, expectedConfigVersion: JSONValue, renewDays: Int? = nil) {
        self.agentID = agentID
        self.enabled = enabled
        self.profile = profile
        self.expectedConfigVersion = expectedConfigVersion
        self.renewDays = renewDays
    }

    /// 送出的 args。沒調整期限就完全不放 `renew_days`。
    public var arguments: [String: JSONValue] {
        var args: [String: JSONValue] = [
            "agent_id": .string(agentID),
            "enabled": .bool(enabled),
            "profile": .string(profile),
            "expected_config_version": expectedConfigVersion,
        ]
        if let renewDays {
            args["renew_days"] = .number(Double(renewDays))
        }
        return args
    }

    /// 送出前的檢查；有問題就不送（回傳給使用者看的原因）。
    public func validationIssue(maxRenewDays: Int = AgentUpdate.renewDaysLimit.upperBound) -> String? {
        if agentID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "缺少 Agent。"
        }
        if profile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "請選擇權限模式。"
        }
        if expectedConfigVersion.isNull {
            return "缺少設定版本，為了避免覆蓋其他修改，不會送出。"
        }
        if let renewDays {
            let upper = min(max(maxRenewDays, 1), Self.renewDaysLimit.upperBound)
            if !(Self.renewDaysLimit.lowerBound...upper).contains(renewDays) {
                return "期限只能延長 1 到 \(upper) 天。"
            }
        }
        return nil
    }
}

/// `agent_update` 的回應。內容不拿來顯示（成功後一律重新讀取 `agents`），
/// 只確認不是 200 包著的錯誤物件。
public struct AgentUpdateResult: Decodable, Sendable, Equatable {
    /// 伺服器有回傳新版本時記下來（只供除錯，不拿來代替重新讀取）。
    public var configVersion: JSONValue?

    public init(configVersion: JSONValue? = nil) {
        self.configVersion = configVersion
    }

    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(JSONValue.self)
        guard case .object(let object) = value else {
            throw DecodingError.typeMismatch(JSONValue.self, .init(codingPath: [], debugDescription: "not an update result"))
        }
        if let error = object["error"], !error.isNull {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "update returned an error object"))
        }
        if object["ok"]?.boolValue == false || object["success"]?.boolValue == false {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "update not ok"))
        }
        let nested = object["agent"]?.objectValue
        configVersion = object["config_version"] ?? nested?["config_version"]
    }
}

// MARK: - 編輯中的草稿

/// 一筆要送出的變更（確認視窗與衝突提示用）。
public enum AgentDraftChange: Sendable, Equatable, Hashable {
    case enabled(from: Bool?, to: Bool)
    case profile(from: String?, to: String)
    case renew(days: Int)
}

/// 管理畫面上的草稿：從伺服器的設定開始，使用者改了才有變更。
/// 送出時帶的是建立草稿當下的設定版本；伺服器版本變了就會 409，不會蓋掉別人的修改。
public struct AgentDraft: Sendable, Equatable {
    public let agentID: String
    public let baseConfigVersion: JSONValue?
    public let originalEnabled: Bool?
    public let originalProfile: String?

    public var enabled: Bool
    public var profile: String?
    /// nil＝不調整期限（不送 renew_days）。
    public var renewDays: Int?

    public init(agent: ManagedAgent) {
        agentID = agent.id
        baseConfigVersion = agent.configVersion
        originalEnabled = agent.enabled
        originalProfile = agent.profile
        enabled = agent.enabled ?? false
        profile = agent.profile
        renewDays = nil
    }

    public var changes: [AgentDraftChange] {
        var result: [AgentDraftChange] = []
        if let profile, profile != originalProfile {
            result.append(.profile(from: originalProfile, to: profile))
        }
        if enabled != originalEnabled {
            result.append(.enabled(from: originalEnabled, to: enabled))
        }
        if let renewDays {
            result.append(.renew(days: renewDays))
        }
        return result
    }

    public var hasChanges: Bool { !changes.isEmpty }

    /// 這個草稿是不是根據伺服器目前的設定（版本、狀態、模式都一樣）。
    public func isBased(on agent: ManagedAgent) -> Bool {
        agent.id == agentID
            && agent.configVersion == baseConfigVersion
            && agent.enabled == originalEnabled
            && agent.profile == originalProfile
    }

    /// 要送出的請求；沒有變更、還沒選模式或缺少版本時是 nil。
    public func makeUpdate() -> AgentUpdate? {
        guard hasChanges, let profile, !profile.isEmpty, let baseConfigVersion, !baseConfigVersion.isNull else { return nil }
        return AgentUpdate(agentID: agentID, enabled: enabled, profile: profile, expectedConfigVersion: baseConfigVersion, renewDays: renewDays)
    }
}
