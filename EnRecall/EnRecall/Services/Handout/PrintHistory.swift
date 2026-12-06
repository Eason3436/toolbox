import Foundation
import Observation

/// 印過的字：卡片 id → 最後一次印的時間。產生 PDF 時記下，下次預設跳過（除非選「包含印過的字」）。
/// 存在 Application Support/HandoutHistory.json（不放 SwiftData：不用改 schema）。
/// 最近一次記下的那批可以取消（做了 PDF 但沒印）
@MainActor
@Observable
final class PrintHistory {
    static let shared = PrintHistory(url: URL.applicationSupportDirectory.appending(path: "HandoutHistory.json"))

    private struct Stored: Codable {
        var printed: [String: Date] = [:]
        /// 最近一次記下的 id
        var lastIDs: [String] = []
        /// 最近一次記下之前，這些 id 原本的時間（沒有＝原本沒印過）
        var lastPrevious: [String: Date] = [:]
    }

    private let url: URL?
    private var stored: Stored

    /// url 是 nil：只在記憶體（測試、預覽）
    init(url: URL?) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(Stored.self, from: data) {
            stored = decoded
        } else {
            stored = Stored()
        }
    }

    var printedIDs: Set<String> { Set(stored.printed.keys) }
    var count: Int { stored.printed.count }
    /// 最近一次記下了幾個字（0＝沒有可以取消的）
    var lastBatchCount: Int { stored.lastIDs.count }

    func contains(_ id: String) -> Bool { stored.printed[id] != nil }

    func printedAt(_ id: String) -> Date? { stored.printed[id] }

    /// 這次印的字記下來
    func record(_ ids: [String], at date: Date = Date()) {
        var seen: Set<String> = []
        let unique = ids.filter { seen.insert($0).inserted }
        guard !unique.isEmpty else { return }
        stored.lastPrevious = stored.printed.filter { seen.contains($0.key) }
        stored.lastIDs = unique
        for id in unique { stored.printed[id] = date }
        save()
    }

    /// 取消最近一次：那些字回到記下之前的樣子
    func undoLast() {
        guard !stored.lastIDs.isEmpty else { return }
        for id in stored.lastIDs { stored.printed[id] = stored.lastPrevious[id] }
        stored.lastIDs = []
        stored.lastPrevious = [:]
        save()
    }

    /// 全部當成沒印過
    func reset() {
        stored = Stored()
        save()
    }

    private func save() {
        guard let url else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(stored) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
