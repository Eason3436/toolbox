import CryptoKit
import Foundation

/// 這支手機在 Supabase 的登記狀態。
/// 手機不能自己認領專案：管理員要先把登記碼（Token 的 SHA-256）寫進 ledger_owner，見 Ledger/supabase/README.md。
enum CloudBinding: Equatable {
    /// 登記碼對得上
    case bound
    /// 專案還沒有登記任何手機
    case unregistered
    /// 專案登記的是另一支手機
    case otherPhone
    /// 沒通過，但後端太舊、沒有 ledger_binding_status，分不出是哪一種
    case notAccepted

    /// 登記碼：跟資料庫的 encode(digest(token, 'sha256'), 'hex') 一樣。單向，看不出原本的 Token
    static func deviceCode(token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// ledger_claim 回 JSON 布林值
    static func isAccepted(_ claim: Data) -> Bool {
        (try? JSONDecoder().decode(Bool.self, from: claim)) == true
    }

    /// ledger_binding_status 回 JSON 字串；nil 代表後端沒有這個函式
    init(status: Data?) {
        let value = status.flatMap { try? JSONDecoder().decode(String.self, from: $0) }
        switch value {
        case "unregistered": self = .unregistered
        case "other": self = .otherPhone
        default: self = .notAccepted
        }
    }
}
