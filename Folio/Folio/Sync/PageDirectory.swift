import Foundation
import SwiftData

/// 頁面之間的上下關係（工作區樹、麵包屑、搜尋結果的所在位置）
@MainActor
struct PageDirectory {
    let byID: [String: PageRecord]

    init(context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<PageRecord>())) ?? []
        self.init(pages: all)
    }

    init(pages: [PageRecord]) {
        var map: [String: PageRecord] = [:]
        for page in pages { map[page.notionID] = page }
        byID = map
    }

    /// 上層頁面（由近到遠）
    func ancestors(of page: PageRecord, limit: Int = 6) -> [PageRecord] {
        var result: [PageRecord] = []
        var current = page
        var visited: Set<String> = [page.notionID]
        while result.count < limit, let parentID = current.parentID, let parent = byID[parentID], !visited.contains(parentID) {
            result.append(parent)
            visited.insert(parentID)
            current = parent
        }
        return result
    }

    /// 「學校 › 上課筆記」
    func path(of page: PageRecord) -> String {
        ancestors(of: page, limit: 3).reversed().map(\.displayTitle).joined(separator: " › ")
    }

    /// 只查需要的上層（不必把所有頁面讀進來），畫面上用這個
    static func path(of page: PageRecord, context: ModelContext, limit: Int = 3) -> String {
        var titles: [String] = []
        var visited: Set<String> = [page.notionID]
        var next = page.parentID
        while titles.count < limit, let id = next, !visited.contains(id) {
            visited.insert(id)
            var descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.notionID == id })
            descriptor.fetchLimit = 1
            guard let parent = try? context.fetch(descriptor).first else { break }
            titles.append(parent.displayTitle)
            next = parent.parentID
        }
        return titles.reversed().joined(separator: " › ")
    }

    func parentTitle(of page: PageRecord) -> String? {
        page.parentID.flatMap { byID[$0] }?.displayTitle
    }
}

extension PageRecord {
    /// 資料庫裡的一列（不放進工作區樹，在資料庫畫面裡看）
    var isDatabaseRow: Bool { parentKind == .dataSource || parentKind == .database && kind == .page }
}
