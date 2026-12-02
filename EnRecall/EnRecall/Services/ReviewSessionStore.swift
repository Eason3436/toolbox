import Foundation

/// 清單（考前清單或自主單字書）裡從哪一區開始背
enum StudyScope: String, Codable, Hashable {
    case examToday
    case examOverdue
    case examUnscheduled
    case examUpcoming
    /// 自主單字書：這個牌組今天到期的複習＋新字（照 FSRS 和每天新卡）
    case wordbook

    init?(_ section: ExamStudyPlanner.Section) {
        switch section {
        case .today: self = .examToday
        case .overdue: self = .examOverdue
        case .unscheduled: self = .examUnscheduled
        case .upcoming: self = .examUpcoming
        case .completed: return nil
        }
    }

    var examSection: ExamStudyPlanner.Section? {
        switch self {
        case .examToday: .today
        case .examOverdue: .overdue
        case .examUnscheduled: .unscheduled
        case .examUpcoming: .upcoming
        case .wordbook: nil
        }
    }

    var title: String {
        examSection?.title ?? "自主單字書"
    }
}

/// 一次背幾個：零碎時間 3／5 個，或專注背（不限量）
enum StudyBatch: Hashable, Codable {
    case quick(Int)
    case focus

    var limit: Int? {
        if case .quick(let n) = self { return n }
        return nil
    }

    var title: String {
        switch self {
        case .quick(let n): "\(n) 個"
        case .focus: "專注"
        }
    }

    static let options: [StudyBatch] = [.quick(3), .quick(5), .focus]
}

/// 中斷續接用的回合狀態：只記這一輪固定的字序和背到第幾個，不另存一份記憶／FSRS 進度
/// （評分當下就存進卡片和清單連結了）。每個清單一份，完成或放棄才清掉
struct ReviewSessionSnapshot: Codable, Equatable {
    var deckID: String
    var scope: StudyScope
    /// 3／5；nil＝專注（不限量）
    var limit: Int?
    /// 這一輪固定的卡片順序（開始時就決定，中途新加的字不插進來）
    var cardIDs: [String]
    /// 下一張是 cardIDs 的第幾個（前面的都評過了）
    var cursor: Int
    var updatedAt: Date

    var remainingIDs: [String] { Array(cardIDs.dropFirst(min(cursor, cardIDs.count))) }
    var isFinished: Bool { cursor >= cardIDs.count }
}

/// 回合狀態存在 UserDefaults（key 含 deckID）
struct ReviewSessionStore {
    var defaults: UserDefaults = .standard

    static let shared = ReviewSessionStore()

    static func key(deckID: String) -> String { "reviewSession." + deckID }

    func load(deckID: String) -> ReviewSessionSnapshot? {
        guard let data = defaults.data(forKey: Self.key(deckID: deckID)),
              let snapshot = try? JSONDecoder().decode(ReviewSessionSnapshot.self, from: data),
              snapshot.deckID == deckID, !snapshot.isFinished else { return nil }
        return snapshot
    }

    func save(_ snapshot: ReviewSessionSnapshot) {
        guard !snapshot.isFinished else {
            clear(deckID: snapshot.deckID)
            return
        }
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: Self.key(deckID: snapshot.deckID))
    }

    func clear(deckID: String) {
        defaults.removeObject(forKey: Self.key(deckID: deckID))
    }

    /// 續接時：已刪的卡、已經移出清單的卡、這份清單已經完成的字略過，同一張卡只留一次。
    /// 剩下的當作新的固定字序，游標從 0 開始
    static func resumable(_ snapshot: ReviewSessionSnapshot, isValid: (String) -> Bool) -> ReviewSessionSnapshot {
        var seen: Set<String> = []
        let ids = snapshot.remainingIDs.filter { isValid($0) && seen.insert($0).inserted }
        var result = snapshot
        result.cardIDs = ids
        result.cursor = 0
        return result
    }
}
