import Foundation

/// 管理 API 的錯誤（規格書 §5.3）。訊息只放對使用者有意義的文字，不放 token、header 或私人正文。
public enum HubAPIError: Error, Sendable, Equatable {
    /// 這個版本沒有設定後端網址或 publishable key。
    case notConfigured
    /// 原生管理 API 尚未部署（現有 V1 只接受本機網頁 Origin）。
    case nativeEndpointNotDeployed
    /// 設定指到只給本機網頁用的 V1。
    case webOnlyEndpoint
    case notSignedIn
    /// 401 刷新一次後仍失敗，或 refresh token 已失效：要重新登入。
    case sessionExpired
    /// 403：未獲授權、Origin 不符或 session 已失效。不重試、不用 Agent token 代替。
    case forbidden(serverMessage: String?)
    /// 400：請求無效；不自動重送。
    case badRequest(serverMessage: String?)
    /// 404：端點不存在（API 版本或部署問題）。
    case endpointNotFound
    /// 429：重試後仍被限流。
    case rateLimited
    /// 5xx：重試後仍失敗。
    case server(status: Int)
    case unexpectedStatus(Int)
    case offline
    case timedOut
    case network(code: Int)
    /// 回應格式不符；`detail` 只有欄位路徑，沒有資料內容。
    case decoding(detail: String)
    case responseTooLarge
    /// 請求被取消（例如快速切換工作區）。畫面直接忽略，不顯示錯誤。
    case cancelled

    /// 畫面要不要提供「重試」按鈕（使用者手動）。自動重試只在 client 內對 429／5xx／逾時做有上限的退避。
    public var allowsManualRetry: Bool {
        switch self {
        case .rateLimited, .server, .offline, .timedOut, .network, .unexpectedStatus: return true
        case .forbidden, .badRequest, .endpointNotFound, .decoding, .responseTooLarge: return true
        case .notConfigured, .nativeEndpointNotDeployed, .webOnlyEndpoint, .notSignedIn, .sessionExpired, .cancelled: return false
        }
    }

    /// 需要回到登入頁。
    public var requiresSignIn: Bool {
        switch self {
        case .sessionExpired, .notSignedIn: return true
        default: return false
        }
    }
}

extension HubAPIError {
    public struct Presentation: Sendable, Equatable {
        public var title: String
        public var message: String
        public var systemImage: String
        public var serverMessage: String?
    }

    public var presentation: Presentation {
        switch self {
        case .notConfigured:
            return .init(title: "這個版本沒有設定後端",
                         message: "Build 設定裡缺少 Supabase 專案網址或 publishable key，所以不會連線。",
                         systemImage: "wrench.and.screwdriver")
        case .nativeEndpointNotDeployed:
            return .init(title: "原生管理 API 尚未部署",
                         message: "現有的管理 API 只接受本機網頁，iPhone 直接連會被拒絕（403）。等原生入口 ai-hub-ios 部署並通過安全測試後，這裡才會顯示真實資料。",
                         systemImage: "server.rack")
        case .webOnlyEndpoint:
            return .init(title: "API 設定不適用於 App",
                         message: "設定指向只給本機網頁使用的管理 API。App 不會偽造網頁來源去呼叫它。",
                         systemImage: "exclamationmark.shield")
        case .notSignedIn:
            return .init(title: "尚未登入", message: "請先登入個人帳號。", systemImage: "person.crop.circle.badge.questionmark")
        case .sessionExpired:
            return .init(title: "登入已失效", message: "請重新登入。", systemImage: "person.crop.circle.badge.exclamationmark")
        case .forbidden(let message):
            return .init(title: "沒有權限",
                         message: "伺服器拒絕這個請求：可能未獲授權，或登入已失效。這不代表沒有資料。",
                         systemImage: "lock.trianglebadge.exclamationmark",
                         serverMessage: message)
        case .badRequest(let message):
            return .init(title: "請求無效", message: "伺服器無法處理這個請求。", systemImage: "exclamationmark.triangle", serverMessage: message)
        case .endpointNotFound:
            return .init(title: "找不到 API", message: "伺服器沒有這個端點，可能是 API 版本或部署問題。", systemImage: "questionmark.folder")
        case .rateLimited:
            return .init(title: "請求太頻繁", message: "稍後再試。", systemImage: "hourglass")
        case .server(let status):
            return .init(title: "伺服器暫時無法回應", message: "已自動重試，仍失敗（HTTP \(status)）。", systemImage: "exclamationmark.icloud")
        case .unexpectedStatus(let status):
            return .init(title: "無法讀取資料", message: "伺服器回傳 HTTP \(status)。", systemImage: "exclamationmark.icloud")
        case .offline:
            return .init(title: "目前離線", message: "連上網路後再更新。", systemImage: "wifi.slash")
        case .timedOut:
            return .init(title: "連線逾時", message: "已自動重試，仍沒有回應。", systemImage: "clock.badge.exclamationmark")
        case .network(let code):
            return .init(title: "連線失敗", message: "網路錯誤（\(code)）。", systemImage: "network.slash")
        case .decoding:
            return .init(title: "資料格式不符", message: "伺服器回應的格式和 App 預期的不同，可能是 API 版本不一致。", systemImage: "doc.badge.gearshape")
        case .responseTooLarge:
            return .init(title: "回應太大", message: "伺服器回應超過 App 的上限。", systemImage: "externaldrive.badge.exclamationmark")
        case .cancelled:
            return .init(title: "已取消", message: "這個請求已取消。", systemImage: "xmark.circle")
        }
    }
}
