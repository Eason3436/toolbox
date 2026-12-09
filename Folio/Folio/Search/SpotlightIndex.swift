import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Core Spotlight：系統搜尋找得到筆記，也讓 App 內可以用 CSUserQuery 做語意搜尋。
///
/// 設定 → 搜尋 可以關掉「在系統搜尋顯示」；關掉時整個網域刪掉，App 內只用本機全文索引。
/// 排除的頁面（設定 AI 與搜尋排除）不會放進來。
enum SpotlightIndex {
    static let domain = "com.eason3436.folio.pages"
    static let enabledKey = "spotlightEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static func index(_ docs: [SearchDocument]) async {
        guard isEnabled, !docs.isEmpty, CSSearchableIndex.isIndexingAvailable() else { return }
        let items = docs.map { doc -> CSSearchableItem in
            let attributes = CSSearchableItemAttributeSet(contentType: .text)
            attributes.title = doc.title.isEmpty ? "未命名" : doc.title
            attributes.contentDescription = String(doc.body.prefix(300))
            attributes.textContent = String(doc.body.prefix(20_000))
            attributes.contentModificationDate = doc.lastEdited
            if !doc.path.isEmpty { attributes.keywords = doc.path.components(separatedBy: " › ") }
            return CSSearchableItem(uniqueIdentifier: doc.pageID, domainIdentifier: domain, attributeSet: attributes)
        }
        do {
            try await CSSearchableIndex.default().indexSearchableItems(items)
        } catch {
            appLog.error("Spotlight 索引失敗：\(error.localizedDescription, privacy: .public)")
        }
    }

    static func remove(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        try? await CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: ids)
    }

    static func removeAll() async {
        try? await CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domain])
    }

    private nonisolated(unsafe) static var prepared = false

    /// 語意搜尋：用系統的 CSUserQuery（支援度依語言、裝置而定）。失敗或沒結果就回空陣列，由全文索引接手
    static func semanticSearch(_ query: String, limit: Int = 30) async -> [String] {
        guard isEnabled, !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        if !prepared {
            CSUserQuery.prepare()
            prepared = true
        }
        let context = CSUserQueryContext()
        context.fetchAttributes = ["title"]
        context.maxResultCount = limit
        context.enableRankedResults = true
        let userQuery = CSUserQuery(userQueryString: query, userQueryContext: context)
        var ids: [String] = []
        do {
            for try await response in userQuery.responses {
                if Task.isCancelled { userQuery.cancel(); break }
                switch response {
                case .item(let item):
                    ids.append(item.item.uniqueIdentifier)
                default:
                    break
                }
            }
        } catch {
            appLog.info("語意搜尋無法使用：\(error.localizedDescription, privacy: .public)")
        }
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}
