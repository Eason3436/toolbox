import Foundation

/// 判斷一筆帳單是不是自己帳戶之間的資金移轉。
///
/// 銀行帳戶轉錢到 LINE Pay、街口之後再拿去消費：如果儲值記成支出，之後每筆消費又記一次，
/// 同一筆錢就算了兩次。信用卡繳款也一樣（刷卡當下已經記過支出）。
enum TransferHints {
    /// 電子支付、電子票證；每一組裡只要帳戶名稱有其中一個字樣就算同一家
    private static let wallets: [[String]] = [
        ["line pay", "linepay", "ipass money", "一卡通"],
        ["街口", "jkopay"], ["全支付", "pxpay"], ["悠遊付", "悠遊卡", "easywallet"],
        ["全盈", "+pay"], ["icash"], ["pi 錢包", "pi錢包", "拍錢包"], ["橘子支付", "gama"], ["歐付寶", "opay"], ["台灣pay", "台灣 pay"],
    ]
    private static let topUpWords = ["儲值", "加值", "轉帳", "轉出", "轉入", "提領", "連結扣款儲值"]
    private static let cardPaymentWords = ["信用卡款", "信用卡費", "信用卡繳", "繳卡費", "繳卡款", "卡費", "信用卡扣繳"]

    /// 有沒有提到轉帳、儲值這類動作
    static func mentionsTransfer(_ text: String) -> Bool {
        let t = text.lowercased()
        return topUpWords.contains { t.contains($0) } || isCardPayment(text)
    }

    static func isCardPayment(_ text: String) -> Bool {
        cardPaymentWords.contains { text.contains($0) }
    }

    /// 「LINE Pay Money 儲值」：同時有電子支付的名稱和儲值／轉帳字樣。
    /// 「LINE Pay 全家便利商店」是用 LINE Pay 消費，不算
    static func isWalletTopUp(_ text: String) -> Bool {
        let t = text.lowercased()
        return walletGroup(in: t) != nil && topUpWords.contains { t.contains($0) }
    }

    /// 文字裡提到的電子支付，是使用者的哪一個帳戶
    static func walletAccount(for text: String, in accounts: [AccountInfo]) -> AccountInfo? {
        guard let group = walletGroup(in: text.lowercased()) else { return nil }
        return accounts.first { account in
            let name = account.name.lowercased()
            return group.contains { name.contains($0) }
        }
    }

    private static func walletGroup(in lowercased: String) -> [String]? {
        wallets.first { group in group.contains { lowercased.contains($0) } }
    }
}
