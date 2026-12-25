import Foundation

/// 照片裡的文字是發票，還是付款／銀行通知的截圖。兩種走不同的既有解析器
enum PhotoTextKind: Equatable {
    case receipt, payment

    static func classify(_ text: String, layout: ReceiptLayoutParser.Result) -> PhotoTextKind {
        let t = ReceiptLayoutParser.normalize(text)
        // 有發票號碼、讀得出品項，或有發票才有的字樣
        if layout.invoiceNumber != nil || layout.itemsAreReliable || layout.foundHeader { return .receipt }
        if ["發票", "統一編號", "統編", "營業人", "隨機碼", "收據"].contains(where: { t.contains($0) }) { return .receipt }
        let payment = ["付款成功", "付款完成", "付款金額", "交易成功", "交易金額", "交易結果", "轉帳成功", "轉帳金額", "刷卡", "消費通知",
                       "扣款", "入帳", "LINE Pay", "街口", "全支付", "悠遊付", "Apple Pay", "儲值", "可用餘額", "帳戶餘額"]
        return payment.contains { t.localizedCaseInsensitiveContains($0) } ? .payment : .receipt
    }
}
