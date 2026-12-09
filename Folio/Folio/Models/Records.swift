import Foundation
import SwiftData

/// 項目種類：一般頁面、資料庫（容器）、資料來源（真正放資料列的地方）
enum PageKind: String, Codable, Sendable {
    case page
    case database
    case dataSource
}

/// 上層種類，對應 Notion 的 parent.type
enum ParentKind: String, Codable, Sendable {
    case workspace
    case page
    case block
    case database
    case dataSource
    case unknown
}

/// 本機快取的一個 Notion 頁面／資料庫／資料來源。
/// Notion 是權威來源；這裡只是讓 App 打開就有東西看、離線也能讀。
@Model
final class PageRecord {
    #Index<PageRecord>([\.parentID], [\.lastEditedTime])

    /// Notion 原始 ID（小寫、有連字號）
    @Attribute(.unique) var notionID: String
    var kindRaw: String
    var title: String
    /// emoji 圖示（沒有或是圖片時為 nil）
    var iconEmoji: String?
    var parentID: String?
    var parentKindRaw: String
    /// 資料來源所屬的資料庫 ID（kind = dataSource 時）
    var databaseID: String?
    var url: String?
    var createdTime: Date?
    var lastEditedTime: Date
    /// 原始 properties（資料庫列才有用），保留 Notion 的 JSON
    var propertiesJSON: Data?

    // 內容快取
    /// 抓內容時頁面的 last_edited_time
    var contentEditedTime: Date?
    var contentFetchedAt: Date?
    /// 內容雜湊：摘要等 AI 快取用它判斷是否過期
    var contentHash: String?
    /// 純文字（搜尋、摘要用）
    var plainText: String?

    // 使用者狀態（只在本機）
    var isFavorite: Bool = false
    var favoriteOrder: Int = 0
    var lastViewedAt: Date?
    /// 排除在 AI 分析與系統搜尋之外
    var isExcluded: Bool = false
    /// 示範資料（還沒連接 Notion 時給人試用介面）
    var isSample: Bool = false
    /// 最近一次完整同步時是否還看得到（看不到 = 刪除、封存或撤銷授權）
    var lastSeenSyncID: String?

    init(notionID: String, kind: PageKind, title: String, parentID: String?, parentKind: ParentKind, lastEditedTime: Date) {
        self.notionID = notionID
        self.kindRaw = kind.rawValue
        self.title = title
        self.parentID = parentID
        self.parentKindRaw = parentKind.rawValue
        self.lastEditedTime = lastEditedTime
    }

    var kind: PageKind { PageKind(rawValue: kindRaw) ?? .page }
    var parentKind: ParentKind { ParentKind(rawValue: parentKindRaw) ?? .unknown }
    var displayTitle: String { title.isEmpty ? "未命名" : title }
    var hasContent: Bool { contentFetchedAt != nil }

    var properties: [String: JSONValue] {
        guard let propertiesJSON, let json = JSONValue.decode(propertiesJSON) else { return [:] }
        return json.object ?? [:]
    }

    /// 在 Notion 開啟的網址
    var notionURL: URL? {
        if let url, let u = URL(string: url) { return u }
        return URL(string: "https://www.notion.so/" + notionID.replacingOccurrences(of: "-", with: ""))
    }
}

/// 頁面裡的一個區塊。原始 JSON 原樣保存，App 不支援的區塊也不會遺失。
@Model
final class BlockRecord {
    #Index<BlockRecord>([\.pageID])

    /// pageID/blockID：同步區塊的內容可能同時出現在兩個頁面，所以用頁面＋區塊當唯一鍵
    @Attribute(.unique) var key: String
    var blockID: String
    var pageID: String
    /// 上層區塊；nil 代表頁面最上層
    var parentBlockID: String?
    /// 在同一層裡的順序
    var order: Int
    var depth: Int
    var type: String
    var hasChildren: Bool
    @Attribute(.externalStorage) var raw: Data
    var lastEditedTime: Date?

    init(blockID: String, pageID: String, parentBlockID: String?, order: Int, depth: Int, type: String, hasChildren: Bool, raw: Data, lastEditedTime: Date?) {
        self.key = pageID + "/" + blockID
        self.blockID = blockID
        self.pageID = pageID
        self.parentBlockID = parentBlockID
        self.order = order
        self.depth = depth
        self.type = type
        self.hasChildren = hasChildren
        self.raw = raw
        self.lastEditedTime = lastEditedTime
    }
}

/// 摘要形式
enum SummaryStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case brief
    case detailed
    case bullets

    var id: String { rawValue }
    var label: String {
        switch self {
        case .brief: "簡短摘要"
        case .detailed: "詳細摘要"
        case .bullets: "條列重點"
        }
    }
}

/// AI 摘要快取：記錄頁面、內容版本、生成時間、提示詞版本。內容一改就視為過期，不拿舊摘要冒充新版本。
@Model
final class SummaryRecord {
    @Attribute(.unique) var key: String
    var pageID: String
    var styleRaw: String
    var text: String
    var contentHash: String
    var promptVersion: Int
    var generatedAt: Date
    /// 長篇筆記分段摘要時為 true
    var wasChunked: Bool

    init(pageID: String, style: SummaryStyle, text: String, contentHash: String, promptVersion: Int, generatedAt: Date, wasChunked: Bool) {
        self.key = Self.key(pageID: pageID, style: style)
        self.pageID = pageID
        self.styleRaw = style.rawValue
        self.text = text
        self.contentHash = contentHash
        self.promptVersion = promptVersion
        self.generatedAt = generatedAt
        self.wasChunked = wasChunked
    }

    static func key(pageID: String, style: SummaryStyle) -> String { pageID + "|" + style.rawValue }
    var style: SummaryStyle { SummaryStyle(rawValue: styleRaw) ?? .brief }
}
