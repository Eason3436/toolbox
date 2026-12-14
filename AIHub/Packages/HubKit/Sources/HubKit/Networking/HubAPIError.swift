import Foundation

/// 管理 API 的錯誤（規格書 §5.3）。訊息只放對使用者有意義的文字，不放 token、header 或私人正文。
public enum HubAPIError: Error, Sendable, Equatable {
    /// 沒有設定後端網址或 publishable key。
    case notConfigured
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
    /// 409：設定版本衝突（寫入時伺服器上的設定已經被改過）。不重送、不覆蓋，要重新讀取。
    case conflict(serverMessage: String?)
    /// 送出前就發現的問題（例如天數超出範圍）；沒有送出任何請求。
    case invalidInput(String)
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
        case .forbidden, .badRequest, .endpointNotFound, .decoding, .responseTooLarge, .conflict: return true
        case .notConfigured, .webOnlyEndpoint, .notSignedIn, .sessionExpired, .cancelled, .invalidInput: return false
        }
    }

    /// 403：可能是登入在伺服器上被撤銷或帳號沒有管理權限。畫面另外提供「重新登入」（使用者自己按，不自動重試）。
    public var offersSignInAgain: Bool {
        if case .forbidden = self { return true }
        return false
    }

    /// 寫入失敗時，伺服器可能已經套用了（逾時、斷線、5xx、回應看不懂）：要重新讀取才知道目前的設定。
    /// 401／403／400／409／404 和送出前的檢查都確定沒有套用。
    public var writeOutcomeUncertain: Bool {
        switch self {
        case .timedOut, .network, .server, .unexpectedStatus, .decoding, .responseTooLarge, .rateLimited: return true
        default: return false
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
        /// 給回報問題用的技術細節（只有欄位路徑或狀態碼，不含資料內容）。
        public var technicalDetail: String?
    }

    public var presentation: Presentation {
        switch self {
        case .notConfigured:
            return .init(title: "還沒設定後端",
                         message: "缺少 Supabase 專案網址或 publishable key，所以不會連線。請登出後在登入頁輸入後端設定。",
                         systemImage: "wrench.and.screwdriver")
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
                         message: "伺服器拒絕這個請求：這個帳號可能沒有管理權限，或登入已在伺服器上被撤銷。這不代表沒有資料。",
                         systemImage: "lock.trianglebadge.exclamationmark",
                         serverMessage: message,
                         technicalDetail: "HTTP 403")
        case .badRequest(let message):
            return .init(title: "請求無效", message: "伺服器無法處理這個請求。", systemImage: "exclamationmark.triangle", serverMessage: message, technicalDetail: "HTTP 400")
        case .endpointNotFound:
            return .init(title: "找不到管理 API", message: "伺服器上沒有這個 Edge Function，可能是名稱或部署有問題。", systemImage: "questionmark.folder", technicalDetail: "HTTP 404")
        case .conflict(let message):
            return .init(title: "設定已被其他地方更新",
                         message: "你編輯的期間，伺服器上的設定已經改變。App 沒有覆蓋，會重新讀取最新設定，請確認後再改一次。",
                         systemImage: "arrow.triangle.2.circlepath",
                         serverMessage: message,
                         technicalDetail: "HTTP 409")
        case .invalidInput(let reason):
            return .init(title: "沒有送出", message: reason, systemImage: "exclamationmark.triangle")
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
        case .decoding(let detail):
            return .init(title: "資料格式不符", message: "伺服器回應的格式和 App 預期的不同，可能是 API 版本不一致。App 不會用空白或範例資料代替。", systemImage: "doc.badge.gearshape", technicalDetail: detail)
        case .responseTooLarge:
            return .init(title: "回應太大", message: "伺服器回應超過 App 的上限。", systemImage: "externaldrive.badge.exclamationmark")
        case .cancelled:
            return .init(title: "已取消", message: "這個請求已取消。", systemImage: "xmark.circle")
        }
    }
}
