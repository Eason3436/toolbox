import Foundation

/// CSV／TSV 文字 → 一列一列的欄位。支援引號、欄位內換行、分號與 Tab 分隔、BOM。
enum CSVTable {
    static func rows(from raw: String) -> [[String]] {
        var text = raw
        if text.unicodeScalars.first?.value == 0xFEFF { text.unicodeScalars.removeFirst() }
        let delimiter = delimiter(in: text)
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false

        func endField() {
            row.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
            field = ""
        }
        func endRow() {
            endField()
            if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
            row = []
        }

        var iterator = text.makeIterator()
        var pending = iterator.next()
        while let c = pending {
            pending = iterator.next()
            if quoted {
                if c == "\"" {
                    // 兩個引號代表一個引號字元
                    if pending == "\"" { field.append(c); pending = iterator.next() } else { quoted = false }
                } else {
                    field.append(c)
                }
            } else if c == "\"", field.allSatisfy(\.isWhitespace) {
                field = ""
                quoted = true
            } else if c == delimiter {
                endField()
            } else if c.isNewline {
                endRow()
            } else {
                field.append(c)
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    /// 前幾行裡（引號外）出現最多的分隔符號
    private static func delimiter(in text: String) -> Character {
        var counts: [Character: Int] = [:]
        var quoted = false
        var lines = 0
        for c in text {
            if c == "\"" { quoted.toggle() }
            guard !quoted else { continue }
            if c.isNewline {
                lines += 1
                if lines >= 20 { break }
            } else if c == "," || c == ";" || c == "\t" {
                counts[c, default: 0] += 1
            }
        }
        return [",", "\t", ";"].max { counts[$0, default: 0] < counts[$1, default: 0] } ?? ","
    }
}
