import Foundation

/// ISO 8601 時間解析：有／沒有小數秒（任意位數）、Z 或 ±HH:MM／±HHMM／±HH，
/// 也接受 Postgres 以空白分隔日期與時間的寫法。沒有時區時當成 UTC。
/// 自己解析而不用 ISO8601DateFormatter：後者不是 Sendable，對 6 位小數秒的處理也隨系統版本不同。
public enum HubDate {
    public static func parse(_ raw: String) -> Date? {
        let text = Array(raw.trimmingCharacters(in: .whitespaces).utf8)
        var index = 0

        func digits(_ count: Int) -> Int? {
            guard index + count <= text.count else { return nil }
            var value = 0
            for offset in 0..<count {
                let byte = text[index + offset]
                guard byte >= 48, byte <= 57 else { return nil }
                value = value * 10 + Int(byte - 48)
            }
            index += count
            return value
        }

        func expect(_ byte: UInt8) -> Bool {
            guard index < text.count, text[index] == byte else { return false }
            index += 1
            return true
        }

        guard let year = digits(4), expect(UInt8(ascii: "-")),
              let month = digits(2), expect(UInt8(ascii: "-")),
              let day = digits(2)
        else { return nil }

        var hour = 0, minute = 0, second = 0
        var nanos = 0
        var offsetSeconds = 0

        if index < text.count {
            let separator = text[index]
            guard separator == UInt8(ascii: "T") || separator == UInt8(ascii: "t") || separator == UInt8(ascii: " ") else {
                return nil
            }
            index += 1
            guard let h = digits(2), expect(UInt8(ascii: ":")), let m = digits(2) else { return nil }
            hour = h
            minute = m
            if expect(UInt8(ascii: ":")) {
                guard let s = digits(2) else { return nil }
                second = s
            }
            if index < text.count, text[index] == UInt8(ascii: ".") || text[index] == UInt8(ascii: ",") {
                index += 1
                var fraction = 0
                var scale = 0
                while index < text.count, text[index] >= 48, text[index] <= 57 {
                    if scale < 9 {
                        fraction = fraction * 10 + Int(text[index] - 48)
                        scale += 1
                    }
                    index += 1
                }
                guard scale > 0 else { return nil }
                for _ in scale..<9 { fraction *= 10 }
                nanos = fraction
            }
            if index < text.count {
                let sign = text[index]
                if sign == UInt8(ascii: "Z") || sign == UInt8(ascii: "z") {
                    index += 1
                } else if sign == UInt8(ascii: "+") || sign == UInt8(ascii: "-") {
                    index += 1
                    guard let oh = digits(2) else { return nil }
                    var om = 0
                    if expect(UInt8(ascii: ":")) {
                        guard let value = digits(2) else { return nil }
                        om = value
                    } else if let value = digits(2) {
                        om = value
                    }
                    guard oh <= 23, om <= 59 else { return nil }
                    offsetSeconds = (oh * 3600 + om * 60) * (sign == UInt8(ascii: "-") ? -1 : 1)
                } else {
                    return nil
                }
            }
        }
        guard index == text.count else { return nil }
        guard (1...12).contains(month), (1...31).contains(day),
              (0...23).contains(hour), (0...59).contains(minute), (0...60).contains(second)
        else { return nil }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let base = calendar.date(from: components),
              calendar.component(.day, from: base) == day // 拒絕 2 月 30 日這類會被進位的日期
        else { return nil }
        return base.addingTimeInterval(Double(nanos) / 1_000_000_000 - Double(offsetSeconds))
    }

    /// 管理 API 回應用的 JSONDecoder：欄位名稱一律寫在 CodingKeys（不用 convertFromSnakeCase，
    /// 那會連 task_counts 這種字典的 key 一起改掉）。
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = HubDate.parse(raw) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO 8601 date")
            }
            return date
        }
        return decoder
    }
}
