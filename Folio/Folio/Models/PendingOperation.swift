import Foundation
import SwiftData

/// 還沒送到 Notion 的修改。存在 SwiftData：關掉 App、離線、重開機都不會遺失，照建立順序一筆一筆送。
@Model
final class PendingOperation {
    enum Kind: String, Codable, Sendable {
        /// 改區塊的文字或勾選
        case updateBlock
        /// 新增區塊（targetID 是暫時 ID）
        case appendBlock
        /// 刪除區塊（移到 Notion 垃圾桶）
        case trashBlock
        /// 復原剛刪掉的區塊
        case restoreBlock
        /// 改頁面屬性（標題、資料庫欄位）
        case updateProperties
        /// 新增頁面（targetID 是暫時 ID）
        case createPage
    }

    enum State: String, Codable, Sendable {
        /// 等著送
        case pending
        /// 送出後沒收到回應：下次先查證再決定要不要重送
        case uncertain
        /// Notion 上的內容在這段時間被別人改過，要使用者決定
        case conflict
        /// Notion 拒絕（權限、格式），要使用者決定重試或捨棄
        case failed
    }

    @Attribute(.unique) var opID: String
    var createdAt: Date
    var kindRaw: String
    var stateRaw: String
    /// 這個修改屬於哪一頁（同一頁的修改照順序送）
    var pageID: String
    /// 區塊或頁面 ID
    var targetID: String
    /// 新增區塊的上層（頁面或區塊）、新增頁面的上層
    var parentID: String?
    /// 新增區塊要放在哪個區塊後面
    var anchorID: String?
    /// 要送給 Notion 的 JSON
    var payload: Data
    /// 修改前的樣子：偵測衝突、捨棄修改時還原
    var baseJSON: Data?
    /// 衝突時 Notion 上的版本
    var remoteJSON: Data?
    /// 修改前、修改後的內容指紋（BlockWrite.fingerprint）
    var baseFingerprint: String?
    var intendedFingerprint: String?
    /// 使用者選了「保留我的版本」：不再檢查衝突
    var force: Bool = false
    var attempts: Int = 0
    var lastError: String?
    /// 給人看的說明（例如「修改：期末報告⋯」）
    var summary: String

    init(kind: Kind, pageID: String, targetID: String, payload: JSONValue, summary: String) {
        opID = UUID().uuidString
        createdAt = .now
        kindRaw = kind.rawValue
        stateRaw = State.pending.rawValue
        self.pageID = pageID
        self.targetID = targetID
        self.payload = payload.encoded()
        self.summary = summary
    }

    var kind: Kind { Kind(rawValue: kindRaw) ?? .updateBlock }

    var state: State {
        get { State(rawValue: stateRaw) ?? .pending }
        set { stateRaw = newValue.rawValue }
    }

    var payloadJSON: JSONValue { JSONValue.decode(payload) ?? .null }
    var base: JSONValue? { baseJSON.flatMap(JSONValue.decode) }
    var remote: JSONValue? { remoteJSON.flatMap(JSONValue.decode) }

    var needsAttention: Bool { state == .conflict || state == .failed }
}
