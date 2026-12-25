import Foundation
import Vision
import UIKit
import FoundationModels

/// 付款方式：從捷徑送來的文字判斷（使用者會在文字裡標註）
enum PayMethod {
    static let names = ["LINE Pay", "Apple Pay", "Google Pay", "街口支付", "街口", "全支付", "悠遊付", "Samsung Pay", "台灣Pay", "Pi 錢包"]

    /// 商家名稱裡的付款方式字樣去掉（付款方式不是商家）；整個都是付款方式就回傳空字串
    static func strip(from merchant: String) -> String {
        var m = merchant
        for n in names {
            m = m.replacingOccurrences(of: n, with: "", options: .caseInsensitive)
        }
        m = m.replacingOccurrences(of: "付款", with: "").replacingOccurrences(of: "消費", with: "")
        return m.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    static func isPayMethod(_ title: String) -> Bool {
        let t = title.replacingOccurrences(of: " ", with: "").lowercased()
        return !t.isEmpty && names.contains { $0.replacingOccurrences(of: " ", with: "").lowercased() == t }
    }

    static func detect(in text: String) -> String? {
        let t = text.lowercased().replacingOccurrences(of: " ", with: "")
        if t.contains("linepay") { return "LINE Pay" }
        if t.contains("applepay") { return "Apple Pay" }
        if t.contains("googlepay") { return "Google Pay" }
        if t.contains("街口") { return "街口支付" }
        // 錢包「感應卡片時」的自動化：文字以「在 位置 …」開頭並帶有卡片名稱，就是 Apple Pay 感應
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("在"),
           ["visa", "mastercard", "jcb", "金融卡", "信用卡", "簽帳卡", "debit", "credit"].contains(where: { t.contains($0) }) {
            return "Apple Pay"
        }
        return nil
    }
}

/// 發票內容（只存文字）
struct Receipt: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        var name: String
        var quantity: Double
        var price: Double
        var id: String { name + "\(price)" }
    }
    var store: String
    var invoiceNumber: String
    var date: String
    var items: [Item]
    var total: Double
    var address: String?
    var importedAt: Date = .now

    var json: String? {
        guard let d = try? JSONEncoder().encode(self) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func from(_ json: String?) -> Receipt? {
        guard let json, let d = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Receipt.self, from: d)
    }
}

@Generable(description: "從發票照片的文字中整理出的內容")
struct AIReceipt {
    @Guide(description: "賣方店名或公司名稱，盡量用一般人熟悉的店名，例如「萊爾富」而不是完整公司名")
    var store: String
    @Guide(description: "發票號碼，例如 GT12710092，沒有就填空字串")
    var invoiceNumber: String
    @Guide(description: "消費日期時間，照抄發票上的格式，沒有就填空字串")
    var date: String
    @Guide(description: "購買的品項，不含小計、合計、找零、載具等行；折扣也列為一項，價格用負數")
    var items: [AIReceiptItem]
    @Guide(description: "發票總金額")
    var total: Double
    @Guide(description: "賣方門市地址或分店名稱（例如「台北信義店」），沒有就填空字串")
    var address: String
    @Guide(description: "依照購買的品項，從分類清單選一個最適合的分類，必須照抄清單中的名稱")
    var category: String
}

@Generable
struct AIReceiptItem {
    @Guide(description: "商品名稱，照抄發票上的品名，例如「重乳黑烏龍奶茶4C」；折扣就填「促銷折扣」等原文。不可以是「小計」「品名」「數量」")
    var name: String
    @Guide(description: "數量，沒寫就是 1")
    var quantity: Double
    @Guide(description: "這一項的小計金額")
    var price: Double
}

enum ReceiptService {
    enum ReceiptError: LocalizedError {
        case noText, aiUnavailable(String), failed(String)
        var errorDescription: String? {
            switch self {
            case .noText: "照片裡讀不到文字，換一張清楚一點的試試。"
            case .aiUnavailable(let s): "Apple Intelligence \(s)"
            case .failed(let s): "辨識失敗：\(s)"
            }
        }
    }

    /// 用 Vision 在 iPhone 上辨識文字（照片用完就丟，不會存），保留每段文字的位置
    static func recognizeObservations(_ data: Data) async throws -> [ReceiptLayoutParser.Observation] {
        guard let photo = UIImage(data: data), let image = photo.cgImage else { throw ReceiptError.noText }
        // 直拍的照片像素是橫的、靠方向標記轉正；沒帶方向 Vision 會看到躺著的字，座標也對不上縮圖
        let orientation = CGImagePropertyOrientation(photo.imageOrientation)
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hant", "en-US"]
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
            return (request.results ?? []).compactMap { o -> ReceiptLayoutParser.Observation? in
                guard let t = o.topCandidates(1).first?.string else { return nil }
                let b = o.boundingBox
                return .init(text: t, minX: b.minX, minY: b.minY, width: b.width, height: b.height)
            }
        }.value
    }

    /// 照片 → 文字 → 版面解析品項／金額，Apple Intelligence 補店名＋建議分類
    @MainActor
    static func analyze(imageData: Data, income: Bool) async throws -> (Receipt, categoryName: String) {
        try await analyze(observations: recognizeObservations(imageData), income: income)
    }

    @MainActor
    static func analyze(observations: [ReceiptLayoutParser.Observation], income: Bool) async throws -> (Receipt, categoryName: String) {
        // 把同一列（高度相近）的文字接成一行，品名、數量、金額才不會被拆開
        let lines = ReceiptLayoutParser.lines(from: observations)
        let text = lines.map { $0.map(\.text).joined(separator: "   ") }.joined(separator: "\n")
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).count > 3 else { throw ReceiptError.noText }
        let layout = ReceiptLayoutParser.parse(lines)
        let layoutItems: [Receipt.Item]? = layout.itemsAreReliable
            ? layout.items.map { .init(name: $0.name, quantity: $0.quantity, price: $0.price) }
            : nil

        // 照版面讀得到的就不讓 AI 猜：品項、合計、發票號碼、日期、地址
        func merged(store: String, invoiceNumber: String, date: String, items: [Receipt.Item],
                    total: Double, address: String) -> Receipt {
            let finalItems = layoutItems ?? items.map(sanitized)
            var finalTotal = layout.total ?? total
            if finalTotal <= 0 { finalTotal = finalItems.reduce(0) { $0 + $1.price } }
            let aiAddress = address.trimmingCharacters(in: .whitespaces)
            // 地址：發票上「地址：」那行最準；沒有就用 AI 的，再沒有從文字裡找地址或「○○門市／○○店」
            let place: String? = layout.address
                ?? (aiAddress.isEmpty ? (BranchMatcher.address(in: text) ?? Self.branchName(in: text)) : aiAddress)
            var storeName = store.trimmingCharacters(in: .whitespaces)
            if storeName.isEmpty, let c = layout.company { storeName = ReceiptLayoutParser.shortStoreName(c) }
            return Receipt(store: storeName,
                           invoiceNumber: layout.invoiceNumber ?? invoiceNumber,
                           date: layout.date ?? date,
                           items: finalItems,
                           total: max(finalTotal, 0),
                           address: place)
        }

        // 沒有 Apple Intelligence：版面讀得出來就照樣用，只是沒有建議分類
        guard NoticeParser.aiAvailable else {
            if layoutItems != nil || layout.total != nil {
                return (merged(store: "", invoiceNumber: "", date: "", items: [], total: 0, address: ""), "")
            }
            throw ReceiptError.aiUnavailable(NoticeParser.aiStatusText)
        }
        let pool = Store.categories(income: income)
        let names = pool.map(\.name)
        let session = LanguageModelSession(instructions: """
        你是記帳 App 的發票整理助理。使用者會給你一張台灣電子發票或收據照片辨識出來的文字（可能有錯字或順序亂掉），
        請整理出店名、發票號碼、日期、購買品項與總金額，並依照「買了什麼東西」選出最適合的分類。
        例如奶茶、咖啡是飲料或下午茶；便當是午餐或晚餐；洗衣精是日用品。只能使用文字裡出現的資訊，不要編造品項。
        每一行通常是「品名   數量   小計」：「x1」「×2」是數量，每一行最右邊的數字是這一項的小計金額，不是數量。
        沒有寫數量就是 1。品名要用商品的名字（例如「重乳黑烏龍奶茶4C」），
        絕對不要把表頭或統計字樣（品名、數量、單價、小計、合計、總計、應稅、找零、載具）當成品名。
        """)
        var prompt = "分類清單：\(names.joined(separator: "、"))\n\n發票文字：\n\(text.prefix(2500))"
        if let items = layoutItems {
            let list = items.map { "\($0.name) ×\($0.quantity.formatted()) 小計 \($0.price.formatted())" }
            prompt += "\n\n已確認的品項：\n" + list.joined(separator: "\n")
        }
        do {
            let r = try await session.respond(to: prompt, generating: AIReceipt.self).content
            let receipt = merged(store: r.store, invoiceNumber: r.invoiceNumber, date: r.date,
                                 items: r.items.map { .init(name: $0.name, quantity: $0.quantity, price: $0.price) },
                                 total: r.total, address: r.address)
            return (receipt, r.category)
        } catch {
            if layoutItems != nil || layout.total != nil {
                return (merged(store: "", invoiceNumber: "", date: "", items: [], total: 0, address: ""), "")
            }
            throw ReceiptError.failed(error.localizedDescription)
        }
    }

    /// AI 的品項：數量明顯是把小計看成數量時改回來
    private static func sanitized(_ item: Receipt.Item) -> Receipt.Item {
        var i = item
        if !i.quantity.isFinite || i.quantity <= 0 { i.quantity = 1 }
        if i.quantity > 1 {
            // 數量跟小計一樣（45 ×45）、或小計是 0（數量其實是金額）
            if i.price == 0 { i.price = i.quantity; i.quantity = 1 }
            else if i.quantity == abs(i.price) { i.quantity = 1 }
            // 數量比小計還大、小計又像數量（45 ×… 小計 1）
            else if i.price > 0, i.quantity >= 10, i.quantity > i.price, i.price <= 20, i.price.rounded() == i.price {
                swap(&i.quantity, &i.price)
            }
        }
        if i.quantity > 999 || (i.quantity.rounded() != i.quantity && i.quantity > 50) { i.quantity = 1 }
        return i
    }

    /// 發票上的分店名稱，例如「彰化林森門市」「信義店」
    static func branchName(in text: String) -> String? {
        let t = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        guard let re = try? NSRegularExpression(pattern: #"[\p{Han}A-Za-z0-9]{2,10}(?:門市|分店|分公司|店)"#) else { return nil }
        let skip = ["便利商店", "商店", "超商", "總店", "本店"]
        for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
            guard let r = Range(m.range, in: t) else { continue }
            let s = String(t[r])
            if skip.contains(where: { s.hasSuffix($0) && s.count <= $0.count + 2 }) { continue }
            if s.hasSuffix("便利商店") || s.hasSuffix("商店") { continue }
            return s
        }
        return nil
    }

}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        self = switch orientation {
        case .up: .up
        case .upMirrored: .upMirrored
        case .down: .down
        case .downMirrored: .downMirrored
        case .left: .left
        case .leftMirrored: .leftMirrored
        case .right: .right
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
}
