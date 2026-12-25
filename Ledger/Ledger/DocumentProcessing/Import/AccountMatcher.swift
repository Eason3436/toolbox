import Foundation

/// 比對帳戶需要的資料（值型別，匯入規劃在背景和測試裡都能用）
struct AccountInfo: Equatable, Sendable {
    var id: UUID
    var name: String
    var cardLast4: String
    var currency: String
    var kind: AccountKind
}

/// 帳戶配對：捷徑記帳、付款截圖、帳單匯入共用同一套規則
enum AccountMatcher {
    /// 指定名稱 → 卡號末四碼 → 文字裡出現的帳戶名稱（最長的優先）；都對不上回傳 nil
    static func match(name: String = "", last4: String = "", text: String = "", in accounts: [AccountInfo]) -> AccountInfo? {
        let wanted = name.trimmingCharacters(in: .whitespaces)
        if !wanted.isEmpty {
            if let hit = accounts.first(where: { $0.name == wanted })
                ?? accounts.first(where: { $0.name.localizedCaseInsensitiveContains(wanted) }) { return hit }
        }
        if !last4.isEmpty, let hit = accounts.first(where: { !$0.cardLast4.isEmpty && $0.cardLast4 == last4 }) { return hit }
        // 例如「台新 VISA 金融卡」裡有帳戶名稱
        let flat = flatten(text)
        guard !flat.isEmpty else { return nil }
        return accounts
            .filter { $0.name.count >= 2 && flat.contains(flatten($0.name)) }
            .max { $0.name.count < $1.name.count }
    }

    private static func flatten(_ s: String) -> String {
        s.replacingOccurrences(of: " ", with: "").lowercased()
    }
}
