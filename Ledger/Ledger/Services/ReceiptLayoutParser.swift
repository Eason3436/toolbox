import Foundation

/// 發票版面解析：不靠 AI，直接從 Vision 認出來的文字和位置讀出品項、數量、小計、合計。
///
/// 台灣電子發票（App 截圖、紙本證明聯）的品項幾乎都是一列一項：
/// `藏-生乳布丁   x1   45`、`促銷折扣   x1   -4`，下面接 `共 3 項   合計 86`。
/// 每一列「最右邊的數字是小計」，`x1`／`×2` 是數量，所以照位置讀比交給 AI 猜穩定。
/// 只用 Foundation，方便單元測試。
enum ReceiptLayoutParser {

    /// Vision 的一個文字框（座標是 0…1、原點在左下，跟 `VNRecognizedTextObservation.boundingBox` 一樣）
    struct Observation: Equatable {
        var text: String
        var minX: Double
        var minY: Double
        var width: Double
        var height: Double
        var midY: Double { minY + height / 2 }
    }

    /// 一列裡的一個字串（一個文字框按空白切開後的一段），x 是 0…1 的水平位置
    struct Token: Equatable {
        var text: String
        var minX: Double
        var maxX: Double
        var midX: Double { (minX + maxX) / 2 }
    }

    typealias Line = [Token]

    struct Item: Equatable {
        var name: String
        var quantity: Double
        /// 這一項的小計（折扣是負數）
        var price: Double
    }

    struct Result: Equatable {
        var items: [Item] = []
        /// 「合計 86」「總計：86」
        var total: Double?
        /// 「共 3 項」
        var itemCount: Int?
        var invoiceNumber: String?
        /// 統一成 `yyyy/M/d HH:mm:ss`（民國年換成西元）
        var date: String?
        var address: String?
        /// 「萊爾富國際股份有限公司第五五三一營業處」這種完整公司名
        var company: String?
        /// 有找到「品名／數量／小計」表頭
        var foundHeader = false

        var itemsTotal: Double { items.reduce(0) { $0 + $1.price } }

        /// 品項讀得夠可信，可以直接用、不用 AI 的品項
        var itemsAreReliable: Bool {
            guard !items.isEmpty else { return false }
            if let total, abs(itemsTotal - total) < 0.5 { return true }
            // 有表頭而且項數跟「共 N 項」一樣：結構對了，就算某個數字認錯，AI 也只會認成一樣的數字
            if foundHeader, let itemCount, itemCount == items.count { return true }
            return false
        }
    }

    // MARK: - 分列

    /// 把高度相近的文字框接成同一列，每列由左到右
    static func lines(from observations: [Observation]) -> [Line] {
        let sorted = observations
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .sorted { $0.midY > $1.midY }
        var rows: [[Observation]] = []
        for o in sorted {
            if let last = rows.last?.first,
               abs(last.midY - o.midY) < max(last.height, o.height) * 0.55 {
                rows[rows.count - 1].append(o)
            } else {
                rows.append([o])
            }
        }
        return rows.map { row in
            row.sorted { $0.minX < $1.minX }.flatMap(tokens(of:))
        }
    }

    /// 一個文字框按空白切開；位置依字元比例估計（「x1 45」可能被認成同一個框）
    static func tokens(of o: Observation) -> [Token] {
        let text = normalize(o.text)
        let chars = Array(text)
        guard !chars.isEmpty else { return [] }
        var out: [Token] = []
        var start: Int?
        for i in 0...chars.count {
            let isSpace = i == chars.count || chars[i] == " " || chars[i] == "\t"
            if isSpace {
                if let s = start {
                    let piece = String(chars[s..<i])
                    let x0 = o.minX + o.width * Double(s) / Double(chars.count)
                    let x1 = o.minX + o.width * Double(i) / Double(chars.count)
                    out.append(Token(text: piece, minX: x0, maxX: x1))
                    start = nil
                }
            } else if start == nil {
                start = i
            }
        }
        return out
    }

    /// 全形英數轉半形、全形空白轉一般空白
    static func normalize(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            switch u.value {
            case 0xFF01...0xFF5E: out.append(Unicode.Scalar(u.value - 0xFEE0)!)
            case 0x3000: out.append(" ")
            default: out.append(u)
            }
        }
        return String(out)
    }

    // MARK: - 解析

    static func parse(_ lines: [Line]) -> Result {
        var result = Result()
        let texts = lines.map { $0.map(\.text).joined(separator: " ") }
        let joined = texts.joined(separator: "\n")

        result.invoiceNumber = invoiceNumber(in: joined)
        result.date = date(in: joined)
        result.address = texts.lazy.compactMap(address(inLine:)).first
        result.company = texts.lazy.compactMap(company(inLine:)).first

        // 合計、共 N 項：從下面往上找，發票最下面那個才是真的合計
        for t in texts.reversed() {
            if result.total == nil, let v = total(inLine: t) { result.total = v }
            if result.itemCount == nil, let n = itemCount(inLine: t) { result.itemCount = n }
        }

        // 表頭
        var columns: Columns?
        var start = 0
        if let h = lines.firstIndex(where: isHeader) {
            columns = Columns(header: lines[h])
            result.foundHeader = true
            start = h + 1
        }
        // 表尾：合計／總計／共 N 項（紙本的「小計」也算，但不能是表頭那列）
        var end = lines.count
        if let f = lines[start...].firstIndex(where: isFooter) {
            end = f
        }
        guard start < end else { return result }

        var items: [Item] = []
        var pending: [String] = []   // 沒有金額的文字列（品名太長換行）
        for line in lines[start..<end] {
            if let row = itemRow(line, columns: columns) {
                var name = row.name
                if name.isEmpty {
                    name = pending.joined()
                } else if !pending.isEmpty {
                    if items.isEmpty {
                        name = pending.joined() + name
                    } else {
                        items[items.count - 1].name += pending.joined()
                    }
                }
                pending = []
                guard !name.isEmpty, !isStatWord(name) else { continue }
                items.append(Item(name: name, quantity: row.quantity, price: row.price))
            } else if columns != nil {
                let t = line.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                if t.count >= 2, t.contains(where: \.isLetter), !isStatWord(t) { pending.append(t) }
            }
        }
        if !pending.isEmpty, !items.isEmpty { items[items.count - 1].name += pending.joined() }
        result.items = items
        return result
    }

    // MARK: 表頭、表尾

    private struct Columns {
        var name: Double?
        var quantity: Double?
        var unitPrice: Double?
        var amount: Double?

        init(header: Line) {
            for t in header {
                let s = t.text
                if s.contains("品名") || s.contains("品項") || s.contains("商品") { name = name ?? t.midX }
                if s.contains("數量") || s == "量" { quantity = quantity ?? t.midX }
                if s.contains("單價") { unitPrice = unitPrice ?? t.midX }
                if s.contains("小計") || s.contains("金額") || s.contains("總價") || s.contains("價格") { amount = amount ?? t.midX }
            }
        }
    }

    private static func isHeader(_ line: Line) -> Bool {
        let t = line.map(\.text).joined()
        guard t.contains("品名") || t.contains("品項") || t.contains("商品名稱") else { return false }
        return ["數量", "單價", "小計", "金額", "總價"].contains { t.contains($0) }
    }

    private static func isFooter(_ line: Line) -> Bool {
        let t = line.map(\.text).joined()
        if itemCount(inLine: t) != nil { return true }
        if ["合計", "總計", "總金額", "應付", "實付", "找零"].contains(where: { t.contains($0) }) { return true }
        // 紙本發票的「小計 90」：表頭有「小計」欄時不算（那是欄名）
        if t.hasPrefix("小計"), !isHeader(line) { return true }
        return false
    }

    /// 表頭、統計字樣不是品名
    private static func isStatWord(_ name: String) -> Bool {
        let n = name.replacingOccurrences(of: " ", with: "")
        let exact = ["品名", "數量", "單價", "小計", "金額", "合計", "總計", "品項", "商品"]
        if exact.contains(n) { return true }
        let words = ["合計", "總計", "總金額", "找零", "載具", "統編", "統一編號", "隨機碼", "營業人", "地址", "電話",
                     "應稅", "免稅", "稅額", "現金", "信用卡", "卡號", "發票號碼", "應付", "實付"]
        return words.contains { n.contains($0) }
    }

    // MARK: 品項列

    private struct Row { var name: String; var quantity: Double; var price: Double }

    private static func itemRow(_ line: Line, columns: Columns?) -> Row? {
        guard let last = line.last, let price = number(last.text) else { return nil }
        // 品名要在最右邊那個數字的左邊：只有一個數字的列（例如頁碼、表頭裡的數字）不是品項
        var rest = Array(line.dropLast())
        guard !rest.isEmpty else { return nil }

        var quantity: Double?
        var unitPrice: Double?
        var plain: [Token] = []   // 由右往左撿到、沒有 x 記號的數字

        while let t = rest.last {
            if quantity == nil, let q = quantityMark(t.text) {
                quantity = q
                rest.removeLast()
                continue
            }
            if quantity == nil, let (u, q) = unitTimesQuantity(t.text) {
                unitPrice = u
                quantity = q
                rest.removeLast()
                continue
            }
            // 「x」跟數字被拆開：「x」「1」
            if quantity == nil, let q = number(t.text), q > 0, rest.count >= 2, isTimesSign(rest[rest.count - 2].text) {
                quantity = q
                rest.removeLast(2)
                continue
            }
            if plain.count < 2, let v = number(t.text), v >= 0 {
                plain.append(t)
                rest.removeLast()
                continue
            }
            break
        }

        // 沒有 x 記號的數字：看表頭的欄位或乘起來對不對得上，決定是數量、單價還是品名的一部分
        var leftovers: [Token] = []
        let values = plain.map { number($0.text)! }
        if let q = quantity {
            // 已經有數量：剩下的數字乘上數量等於小計才是單價，否則是品名（例如「可樂 600」）
            for (t, v) in zip(plain, values) {
                if unitPrice == nil, approxEqual(v * q, abs(price)) { unitPrice = v } else { leftovers.append(t) }
            }
        } else if plain.count == 2 {
            // plain 是由右往左：plain[1] 在左、plain[0] 在右
            let left = values[1], right = values[0]
            if let c = columns, let qx = c.quantity, let ux = c.unitPrice {
                if qx < ux { quantity = left; unitPrice = right } else { unitPrice = left; quantity = right }
            } else if approxEqual(left * right, abs(price)) {
                if isCount(left) && (!isCount(right) || left <= right) { quantity = left; unitPrice = right }
                else { quantity = right; unitPrice = left }
            } else {
                leftovers = plain
            }
        } else if plain.count == 1 {
            let t = plain[0], v = values[0]
            if let c = columns, c.quantity != nil || c.unitPrice != nil {
                let dq = c.quantity.map { abs($0 - t.midX) } ?? .infinity
                let du = c.unitPrice.map { abs($0 - t.midX) } ?? .infinity
                let dn = c.name.map { abs($0 - t.midX) } ?? .infinity
                if dq < du && dq < dn && isCount(v) { quantity = v }
                else if du < dq && du < dn { unitPrice = v }
                else { leftovers = plain }
            } else if approxEqual(v, abs(price)), v > 0 {
                unitPrice = v
            } else if v > 0, isCount(abs(price) / v), abs(price) / v < v {
                unitPrice = v
                quantity = abs(price) / v
            } else if isCount(v), v <= 50 {
                quantity = v
            } else {
                leftovers = plain
            }
        }

        // 沒有表頭時一定要有數量記號（x1、35x2），不然統編、電話之類的列也會被當成品項
        if columns == nil && quantity == nil { return nil }

        let nameTokens = rest + leftovers.reversed()
        let name = nameTokens.map(\.text).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ":：")))
        if !name.isEmpty && !name.contains(where: \.isLetter) { return nil }

        var q = quantity ?? 1
        if q <= 0 || q > 999 { q = 1 }
        return Row(name: name, quantity: q, price: price)
    }

    // MARK: 數字

    /// 「45」「-4」「–4」「1,280」「$45」「70TX」「45元」→ 數字
    static func number(_ raw: String) -> Double? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        for p in ["NT$", "NT", "$"] where s.hasPrefix(p) { s.removeFirst(p.count) }
        // 紙本發票金額後面的課稅別（TX、T、X）、「元」
        while let c = s.last, c == "T" || c == "X" || c == "元" { s.removeLast() }
        s = s.replacingOccurrences(of: ",", with: "")
        var negative = false
        if let c = s.first, "-–—−‐‑ー一".contains(c) {
            negative = true
            s.removeFirst()
        }
        guard !s.isEmpty, s.first!.isASCII, s.first!.isNumber,
              s.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." }),
              s.filter({ $0 == "." }).count <= 1,
              s.count <= 9,
              let v = Double(s) else { return nil }
        return negative ? -v : v
    }

    private static let timesSigns: Set<Character> = ["x", "X", "×", "*", "✕", "╳"]

    private static func isTimesSign(_ s: String) -> Bool {
        s.count == 1 && timesSigns.contains(s.first!)
    }

    /// 「x1」「×2」「X 3」「*1」；Vision 常把 x1 認成 xl、xI、x|
    static func quantityMark(_ raw: String) -> Double? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        guard let first = s.first, timesSigns.contains(first) else { return nil }
        s.removeFirst()
        s = s.trimmingCharacters(in: .whitespaces)
        if ["l", "I", "|", "i", "!"].contains(s) { return 1 }
        guard let v = number(s), v > 0, !s.hasPrefix("-") else { return nil }
        return v
    }

    /// 「35x2」「35*2」→（單價 35、數量 2）
    static func unitTimesQuantity(_ raw: String) -> (Double, Double)? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard let i = s.firstIndex(where: { timesSigns.contains($0) }), i != s.startIndex else { return nil }
        let a = String(s[..<i]), b = String(s[s.index(after: i)...])
        guard let u = number(a), let q = number(b), u >= 0, q > 0, isCount(q) else { return nil }
        return (u, q)
    }

    private static func isCount(_ v: Double) -> Bool {
        v > 0 && v <= 999 && v.rounded() == v
    }

    private static func approxEqual(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1 }

    // MARK: 其他欄位

    private static func firstMatch(_ pattern: String, in text: String) -> [String?]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: text).map { String(text[$0]) }
        }
    }

    /// 發票號碼：兩個大寫英文字母＋8 碼數字（GT26604846、GT-26604846）
    static func invoiceNumber(in text: String) -> String? {
        guard let g = firstMatch(#"(?<![A-Za-z0-9/])([A-Z]{2})\s?-?\s?(\d{8})(?![0-9])"#, in: text),
              let a = g[1], let b = g[2] else { return nil }
        return a + b
    }

    /// 消費日期時間。先找西元（2026/11/30 14:06:00），再找民國（115/11/30）。
    /// 「115年11-12月」是開獎期別，不是日期，不會被認成日期
    static func date(in text: String) -> String? {
        let time = #"(?:\s*(\d{1,2}):(\d{2})(?::(\d{2}))?)?"#
        for (pattern, roc) in [(#"(?<!\d)(20\d{2})\s?[/\-.]\s?(\d{1,2})\s?[/\-.]\s?(\d{1,2})(?!\d)"# + time, false),
                               (#"(?<!\d)(1\d{2})\s?[/\-.]\s?(\d{1,2})\s?[/\-.]\s?(\d{1,2})(?!\d)"# + time, true)] {
            guard let g = firstMatch(pattern, in: text),
                  var y = g[1].flatMap({ Int($0) }), let mo = g[2].flatMap({ Int($0) }), let d = g[3].flatMap({ Int($0) }),
                  (1...12).contains(mo), (1...31).contains(d) else { continue }
            if roc { y += 1911 }
            var s = "\(y)/\(mo)/\(d)"
            if let h = g[4].flatMap({ Int($0) }), let mi = g[5], h < 24 {
                s += " " + (h < 10 ? "0\(h)" : "\(h)") + ":" + mi
                if let sec = g[6] { s += ":" + sec }
            }
            return s
        }
        return nil
    }

    /// 「地址：彰化縣彰化市林森路200號」→ 彰化縣彰化市林森路200號（後面的地圖圖示等雜字去掉）
    static func address(inLine line: String) -> String? {
        let t = line.replacingOccurrences(of: " ", with: "")
        guard let r = t.range(of: "地址") else { return nil }
        var s = String(t[r.upperBound...])
        while let c = s.first, c == ":" || c == "：" { s.removeFirst() }
        if let end = s.range(of: "號", options: .backwards) { s = String(s[..<end.upperBound]) }
        return s.count >= 4 ? s : nil
    }

    static func company(inLine line: String) -> String? {
        let t = line.replacingOccurrences(of: " ", with: "")
        guard t.contains("有限公司") || t.contains("企業社") || t.contains("商行") else { return nil }
        return t
    }

    /// 完整公司名 → 一般人熟悉的店名：「萊爾富國際股份有限公司第五五三一營業處」→「萊爾富」
    static func shortStoreName(_ company: String) -> String {
        for w in ["國際股份有限公司", "股份有限公司", "國際有限公司", "有限公司", "企業社", "商行"] {
            if let r = company.range(of: w) {
                let s = String(company[..<r.lowerBound])
                if s.count >= 2 { return s }
            }
        }
        return company
    }

    /// 「合計 86」「總計：1,280」「共 3 項 合計 86」
    static func total(inLine line: String) -> Double? {
        let t = line.replacingOccurrences(of: ",", with: "")
        guard let g = firstMatch(#"(?:合計|總計|總金額|應付金額|應付|實付金額|實付)\s*[:：]?\s*(?:NT\$|\$)?\s*(-?\d+(?:\.\d+)?)"#, in: t),
              let v = g[1].flatMap(Double.init) else { return nil }
        return v
    }

    static func itemCount(inLine line: String) -> Int? {
        guard let g = firstMatch(#"共\s*(\d{1,3})\s*[項件]"#, in: line) else { return nil }
        return g[1].flatMap { Int($0) }
    }
}
