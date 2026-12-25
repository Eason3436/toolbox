import Foundation

/// 從一張照片讀出來、還沒寫進帳本的一筆
struct EntryDraft: Equatable, Sendable {
    /// 辨識出來的欄位，用來做轉場
    enum Field: Hashable, CaseIterable, Sendable {
        case amount, merchant, date
    }

    /// 發票才有；付款截圖沒有品項和發票號碼
    var receipt: Receipt?
    var amount: Double
    var merchant: String
    var date: Date?
    var isIncome = false
    var currency: String?
    var categoryName = ""
    var cardLast4 = ""
    var payMethod: String?
    /// 整份文件的文字，用來配對帳戶；不寫進帳本、不寫進日誌
    var text = ""
    /// 使用者該留意的事（例如這看起來是轉帳）
    var notice: String?
    /// 欄位在文件上的位置，0…1、原點在左上角。找不到可靠位置的欄位不放，畫面改用淡入
    var regions: [Field: CGRect] = [:]
}
