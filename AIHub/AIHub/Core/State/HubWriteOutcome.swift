import Foundation
import HubKit

/// 寫入（記憶、關聯、任務）的結果。畫面一律以伺服器為準：成功或不確定都重新讀取。
enum HubWriteOutcome: Equatable {
    /// 伺服器接受。
    case saved(HubWriteResult)
    /// 409：伺服器上的資料已經變了。沒有覆蓋，要重新讀取。
    case conflict(HubAPIError)
    /// 失敗。`uncertain`：可能已經套用（逾時、5xx、回應看不懂…），要重新讀取才知道。
    case failed(HubAPIError, uncertain: Bool)
    /// 登出、登入逾期或請求被取消：畫面不用顯示什麼。
    case abandoned

    /// 伺服器上的資料可能變了，畫面要重新讀取。
    var needsReload: Bool {
        switch self {
        case .saved, .conflict: return true
        case .failed(_, let uncertain): return uncertain
        case .abandoned: return false
        }
    }
}

/// 寫入的共用流程：同一時間只送一個、登出後晚回來的結果不算數、401 逾期交給登入。
@MainActor
final class WriteGate {
    private(set) var isWriting = false
    private var generation = 0
    var onSessionExpired: (@MainActor () -> Void)?

    static let busy = HubWriteOutcome.failed(.invalidInput("上一個變更還在送出，請稍候。"), uncertain: false)

    /// 開始寫入；已經有一個在送時回傳 nil。
    func begin() -> Int? {
        guard !isWriting else { return nil }
        isWriting = true
        return generation
    }

    func finish(_ token: Int, _ result: Result<HubWriteResult, HubAPIError>) -> HubWriteOutcome {
        guard token == generation else { return .abandoned }
        isWriting = false
        switch result {
        case .success(let value):
            return .saved(value)
        case .failure(let error):
            switch error {
            case .cancelled:
                return .abandoned
            case .sessionExpired, .notSignedIn:
                onSessionExpired?()
                return .abandoned
            case .conflict:
                return .conflict(error)
            default:
                return .failed(error, uncertain: error.writeOutcomeUncertain)
            }
        }
    }

    func isCurrent(_ token: Int) -> Bool {
        token == generation
    }

    var currentGeneration: Int { generation }

    func reset() {
        generation += 1
        isWriting = false
    }
}
