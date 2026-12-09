import Foundation
import FoundationModels

/// 裝置端模型能不能用。基本的 Notion 閱讀功能完全不依賴這裡。
enum ModelAvailability: Equatable, Sendable {
    case available
    case appleIntelligenceOff
    case notReady
    case unsupportedDevice
    case disabledInSettings
    case other(String)

    var isAvailable: Bool { self == .available }

    var message: String {
        switch self {
        case .available: "Apple Intelligence 已就緒"
        case .appleIntelligenceOff: "Apple Intelligence 尚未開啟。到「設定 › Apple Intelligence 與 Siri」開啟後就能摘要。"
        case .notReady: "Apple Intelligence 模型還在下載或準備中，稍後再試。"
        case .unsupportedDevice: "這台裝置不支援 Apple Intelligence，筆記仍可正常閱讀。"
        case .disabledInSettings: "已在設定關閉 AI 摘要。"
        case .other(let reason): "Apple Intelligence 目前無法使用（\(reason)）。"
        }
    }
}

/// 統一的模型存取：可用性、建立 session。之後的待辦擷取、問答、每日摘要也從這裡拿模型。
/// 本版只用 Apple 裝置端模型，不把筆記送到任何雲端或第三方 AI。
enum IntelligenceService {
    static let summaryEnabledKey = "ai.summaryEnabled"

    static var summaryEnabled: Bool {
        UserDefaults.standard.object(forKey: summaryEnabledKey) as? Bool ?? true
    }

    static var availability: ModelAvailability {
        guard summaryEnabled else { return .disabledInSettings }
        return systemAvailability
    }

    static var systemAvailability: ModelAvailability {
        switch SystemLanguageModel.default.availability {
        case .available: return .available
        case .unavailable(.appleIntelligenceNotEnabled): return .appleIntelligenceOff
        case .unavailable(.modelNotReady): return .notReady
        case .unavailable(.deviceNotEligible): return .unsupportedDevice
        case .unavailable(let reason): return .other(String(describing: reason))
        }
    }

    /// 摘要屬於「改寫既有內容」，用比較寬鬆的護欄，避免一般課堂筆記被誤擋
    static func session(instructions: String) -> LanguageModelSession {
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        return LanguageModelSession(model: model, instructions: instructions)
    }

    static func describe(_ error: Error) -> String {
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: return "筆記太長，模型一次讀不完。"
            case .guardrailViolation: return "這段內容被 Apple Intelligence 的安全機制擋下，無法摘要。"
            case .unsupportedLanguageOrLocale: return "目前的模型不支援這個語言。"
            case .assetsUnavailable: return "模型暫時無法使用，稍後再試。"
            case .rateLimited, .concurrentRequests: return "系統正忙，稍後再試。"
            default: return "生成失敗，可以再試一次。"
            }
        }
        return "生成失敗，可以再試一次。"
    }
}
