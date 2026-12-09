import Foundation
import SwiftData

/// 同步引擎（第一階段：唯讀）。
///
/// 讀取流程：畫面先顯示本機快取 → 背景向 Notion 取變更 → 局部更新本機資料 → 更新搜尋索引；
/// AI 摘要用內容雜湊判斷是否過期，所以這裡不用另外通知。
/// 不假設 iOS 允許 App 在背景一直跑；回到前景、下拉、打開頁面時才同步。
@MainActor
@Observable
final class SyncEngine {
    enum Phase: Equatable {
        case idle
        case syncing(String)
        case offline
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// 正在抓內容的頁面
    private(set) var loadingPages: Set<String> = []
    /// 頁面內容抓取失敗的原因（畫面用低干擾方式顯示）
    private(set) var pageErrors: [String: String] = [:]
    private(set) var lastSyncedAt: Date?
    private(set) var isConnected = NotionCredentials.isConnected
    private(set) var workspaceName: String?

    private let context: ModelContext
    private let search: SearchService
    private var workspaceTask: Task<Void, Never>?
    private var contentTasks: [String: Task<Void, Never>] = [:]

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let lastSync = "sync.lastSyncedAt"
        static let lastFull = "sync.lastFullSyncAt"
        static let highWater = "sync.highWater"
        static let workspace = "sync.workspaceName"
    }

    init(context: ModelContext, search: SearchService) {
        self.context = context
        self.search = search
        lastSyncedAt = defaults.object(forKey: Keys.lastSync) as? Date
        workspaceName = defaults.string(forKey: Keys.workspace)
    }

    private var client: NotionClient? { NotionClient.stored() }

    // MARK: - 連線

    /// 檢查金鑰可用才存進鑰匙圈；成功後移除示範資料並開始第一次同步
    func connect(token: String) async throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw NotionError.missingToken }
        let probe = NotionClient(token: trimmed)
        let name = try await probe.workspaceName()
        NotionCredentials.save(trimmed)
        isConnected = true
        workspaceName = name
        defaults.set(name, forKey: Keys.workspace)
        SampleWorkspace.remove(from: context)
        await search.removeAll()
        sync(full: true)
    }

    /// 中斷連線：刪掉金鑰和所有快取（含搜尋索引、AI 快取）
    func disconnect() async {
        workspaceTask?.cancel()
        contentTasks.values.forEach { $0.cancel() }
        contentTasks.removeAll()
        NotionCredentials.clear()
        isConnected = false
        workspaceName = nil
        defaults.removeObject(forKey: Keys.workspace)
        await clearCache()
    }

    /// 清除本機快取（頁面、區塊、AI 摘要、搜尋索引）。第一階段沒有待同步的修改，所以不用先送出
    func clearCache() async {
        try? context.delete(model: BlockRecord.self)
        try? context.delete(model: SummaryRecord.self)
        try? context.delete(model: PageRecord.self)
        try? context.save()
        await search.removeAll()
        lastSyncedAt = nil
        for key in [Keys.lastSync, Keys.lastFull, Keys.highWater] { defaults.removeObject(forKey: key) }
        pageErrors.removeAll()
        phase = .idle
        if !isConnected { SampleWorkspace.install(into: context) }
    }

    // MARK: - 工作區

    /// 回到前景時呼叫：一天做一次完整掃描（處理刪除、撤銷授權），其他時候只取最近改過的
    func syncIfNeeded() {
        guard isConnected else { return }
        if let last = lastSyncedAt, Date.now.timeIntervalSince(last) < 60 { return }
        let lastFull = defaults.object(forKey: Keys.lastFull) as? Date
        let needsFull = lastFull.map { Date.now.timeIntervalSince($0) > 86_400 } ?? true
        sync(full: needsFull)
    }

    func sync(full: Bool) {
        guard isConnected, workspaceTask == nil else { return }
        workspaceTask = Task { [weak self] in
            await self?.runWorkspaceSync(full: full)
            self?.workspaceTask = nil
        }
    }

    /// 下拉重新整理：等同步結束
    func refresh() async {
        if workspaceTask == nil { sync(full: false) }
        await workspaceTask?.value
    }

    private func runWorkspaceSync(full: Bool) async {
        guard let client else { return }
        phase = .syncing(full ? "正在同步整個工作區" : "正在檢查更新")
        let syncID = UUID().uuidString
        let highWater = full ? nil : defaults.object(forKey: Keys.highWater) as? Date
        var existing = Dictionary(uniqueKeysWithValues: ((try? context.fetch(FetchDescriptor<PageRecord>())) ?? []).map { ($0.notionID, $0) })
        var newest: Date?
        var completeScan = true
        var cursor: String?
        var changedIDs: [String] = []
        var trashedIDs: [String] = []
        var seen = 0

        do {
            scan: repeat {
                let result = try await client.search(cursor: cursor)
                completeScan = completeScan && result.complete
                for json in result.results {
                    guard let item = NotionItem(json) else { continue }
                    if newest == nil || item.lastEditedTime > newest! { newest = item.lastEditedTime }
                    if let highWater, item.lastEditedTime < highWater.addingTimeInterval(-300) { break scan }
                    if item.inTrash {
                        trashedIDs.append(item.id)
                        continue
                    }
                    let (record, changed) = upsert(item, into: &existing)
                    record.lastSeenSyncID = syncID
                    if changed { changedIDs.append(item.id) }
                    seen += 1
                }
                try context.save()
                phase = .syncing("已同步 \(seen) 個項目")
                cursor = result.hasMore ? result.nextCursor : nil
            } while cursor != nil

            // 完整掃描結束：沒再出現的項目代表已刪除、封存或撤銷授權，連同索引、AI 快取一起移除
            if full && completeScan {
                let gone = existing.values.filter { !$0.isSample && $0.lastSeenSyncID != syncID }.map(\.notionID)
                trashedIDs.append(contentsOf: gone)
            }
            await removePages(trashedIDs)
            await resolveDatabaseParents(client: client)
            await reindexTitles(changedIDs)

            if let newest { defaults.set(newest, forKey: Keys.highWater) }
            if full { defaults.set(Date.now, forKey: Keys.lastFull) }
            lastSyncedAt = .now
            defaults.set(lastSyncedAt, forKey: Keys.lastSync)
            phase = .idle

            // 常用與最近看過的頁面先把內容抓下來，之後離線也能讀
            prefetchHotPages(changed: Set(changedIDs))
        } catch is CancellationError {
            phase = .idle
        } catch let error as NotionError {
            try? context.save()
            phase = error.isOffline ? .offline : .failed(error.localizedDescription)
            if error == .unauthorized { appLog.error("Notion 金鑰無效") }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    @discardableResult
    private func upsert(_ item: NotionItem, into existing: inout [String: PageRecord]) -> (PageRecord, Bool) {
        if let record = existing[item.id] {
            let changed = record.lastEditedTime != item.lastEditedTime || record.title != item.title
            record.kindRaw = item.kind.rawValue
            record.title = item.title
            record.iconEmoji = item.iconEmoji
            // 資料來源已經解析到資料庫的上層時，不要被 search 結果的資料庫 ID 蓋回去
            if !(item.kind == .dataSource && item.parentKind == .database && record.parentKind == .page) {
                record.parentID = item.parentID
                record.parentKindRaw = item.parentKind.rawValue
            }
            record.databaseID = item.databaseID ?? record.databaseID
            record.url = item.url
            record.createdTime = item.createdTime
            record.lastEditedTime = item.lastEditedTime
            if let properties = item.properties, properties.object?.isEmpty == false {
                // 2026-12-01 起搜尋只回標題屬性；已經有完整屬性時，只更新標題，不要把其他屬性洗掉
                record.propertiesJSON = Self.mergeProperties(old: record.propertiesJSON, new: properties)
            }
            record.isSample = false
            return (record, changed)
        }
        let record = PageRecord(notionID: item.id, kind: item.kind, title: item.title, parentID: item.parentID, parentKind: item.parentKind, lastEditedTime: item.lastEditedTime)
        record.iconEmoji = item.iconEmoji
        record.databaseID = item.databaseID
        record.url = item.url
        record.createdTime = item.createdTime
        record.propertiesJSON = item.properties?.encoded()
        context.insert(record)
        existing[item.id] = record
        return (record, true)
    }

    static func mergeProperties(old: Data?, new: JSONValue) -> Data {
        guard let old, var merged = JSONValue.decode(old)?.object, let incoming = new.object else { return new.encoded() }
        for (key, value) in incoming { merged[key] = value }
        return JSONValue.object(merged).encoded()
    }

    /// 資料來源的上層是資料庫；找出資料庫放在哪個頁面，工作區樹才排得進去
    private func resolveDatabaseParents(client: NotionClient) async {
        let descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.kindRaw == "dataSource" && $0.parentKindRaw == "database" })
        guard let sources = try? context.fetch(descriptor), !sources.isEmpty else { return }
        var cache: [String: (String?, ParentKind)] = [:]
        for source in sources.prefix(40) {
            guard let databaseID = source.databaseID ?? source.parentID else { continue }
            if cache[databaseID] == nil {
                guard let json = try? await client.database(databaseID) else { continue }
                cache[databaseID] = NotionItem.parent(json["parent"])
            }
            if let parent = cache[databaseID], let id = parent.0 {
                source.parentID = id
                source.parentKindRaw = parent.1.rawValue
            }
        }
        try? context.save()
    }

    private func removePages(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        let set = Set(ids)
        for id in set {
            try? context.delete(model: BlockRecord.self, where: #Predicate { $0.pageID == id })
            try? context.delete(model: SummaryRecord.self, where: #Predicate { $0.pageID == id })
            try? context.delete(model: PageRecord.self, where: #Predicate { $0.notionID == id })
        }
        try? context.save()
        await search.remove(Array(set))
    }

    // MARK: - 頁面內容

    /// 打開頁面時呼叫。有快取就先顯示，背景檢查有沒有新版本
    func loadContent(_ pageID: String, force: Bool = false) {
        guard isConnected, contentTasks[pageID] == nil else { return }
        loadingPages.insert(pageID)
        contentTasks[pageID] = Task { [weak self] in
            await self?.fetchContent(pageID, force: force)
            self?.contentTasks[pageID] = nil
            self?.loadingPages.remove(pageID)
        }
    }

    func waitForContent(_ pageID: String) async {
        await contentTasks[pageID]?.value
    }

    private func record(_ id: String) -> PageRecord? {
        var descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.notionID == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func fetchContent(_ pageID: String, force: Bool) async {
        guard let client else { return }
        do {
            let pageJSON = try await client.page(pageID)
            guard let item = NotionItem(pageJSON) else { throw NotionError.decoding }
            if item.inTrash {
                await removePages([pageID])
                return
            }
            var existing: [String: PageRecord] = [:]
            if let current = record(pageID) { existing[pageID] = current }
            let (page, _) = upsert(item, into: &existing)
            if let properties = item.properties { page.propertiesJSON = properties.encoded() }

            // last_edited_time 只到分鐘：剛抓完又在同一分鐘內被改過的情況，2 分鐘內一律重抓
            if !force, let editedAt = page.contentEditedTime, editedAt == item.lastEditedTime,
               let fetchedAt = page.contentFetchedAt, fetchedAt.timeIntervalSince(item.lastEditedTime) > 120 {
                try? context.save()
                pageErrors[pageID] = nil
                return
            }

            let rows = try await fetchBlockTree(pageID, client: client)
            try? context.delete(model: BlockRecord.self, where: #Predicate { $0.pageID == pageID })
            for row in rows { context.insert(row) }

            let tree = BlockTree.build(rows.map { BlockTree.Row(blockID: $0.blockID, parentBlockID: $0.parentBlockID, order: $0.order, raw: $0.raw) })
            let text = PlainText.render(tree)
            page.plainText = text
            page.contentHash = PlainText.hash(text)
            page.contentEditedTime = item.lastEditedTime
            page.contentFetchedAt = .now
            registerChildPages(rows, parentPageID: pageID)
            try context.save()
            pageErrors[pageID] = nil
            await reindex([page])
        } catch is CancellationError {
        } catch let error as NotionError {
            switch error {
            case .notFound, .forbidden:
                // 刪除或撤銷授權：本機快取、索引、AI 快取一起移除
                await removePages([pageID])
            default:
                break
            }
            pageErrors[pageID] = error.localizedDescription
            if error.isOffline { phase = .offline }
        } catch {
            pageErrors[pageID] = error.localizedDescription
        }
    }

    /// 依層抓整頁的區塊（子頁面、子資料庫的內容屬於別的頁面，不往下抓）
    private func fetchBlockTree(_ pageID: String, client: NotionClient) async throws -> [BlockRecord] {
        var rows: [BlockRecord] = []
        var queue: [(id: String, parent: String?, depth: Int)] = [(pageID, nil, 0)]
        let maxBlocks = 6_000
        while !queue.isEmpty, rows.count < maxBlocks {
            let (blockID, parent, depth) = queue.removeFirst()
            var cursor: String?
            var order = 0
            repeat {
                let page = try await client.blockChildren(blockID, cursor: cursor)
                for json in page.results {
                    guard let rawID = json["id"]?.string else { continue }
                    let id = NotionID.normalize(rawID)
                    let type = json["type"]?.string ?? "unsupported"
                    let hasChildren = json["has_children"]?.bool ?? false
                    rows.append(BlockRecord(blockID: id, pageID: pageID, parentBlockID: parent, order: order, depth: depth,
                                            type: type, hasChildren: hasChildren, raw: json.encoded(),
                                            lastEditedTime: NotionDate.parse(json["last_edited_time"]?.string)))
                    order += 1
                    if hasChildren, !NoteBlock.childrenBelongElsewhere(type), depth < 12 {
                        queue.append((id, id, depth + 1))
                    }
                }
                cursor = page.hasMore ? page.nextCursor : nil
            } while cursor != nil
        }
        return rows
    }

    /// 內容裡出現的子頁面：工作區樹先知道它們（標題、上層），之後打開再抓內容
    private func registerChildPages(_ rows: [BlockRecord], parentPageID: String) {
        for row in rows where row.type == "child_page" {
            guard record(row.blockID) == nil, let json = JSONValue.decode(row.raw) else { continue }
            let title = json["child_page"]?["title"]?.string ?? ""
            let child = PageRecord(notionID: row.blockID, kind: .page, title: title, parentID: parentPageID, parentKind: .page,
                                   lastEditedTime: row.lastEditedTime ?? .distantPast)
            context.insert(child)
        }
    }

    // MARK: - 資料庫

    /// 打開資料庫時：取回結構，選幾個常用屬性，再查詢列
    func loadDataSource(_ dataSourceID: String) async throws {
        guard let client else { return }
        let schema = try await client.dataSource(dataSourceID)
        let displayable: Set<String> = ["status", "date", "select", "multi_select", "checkbox"]
        let propertyIDs = (schema["properties"]?.object ?? [:]).values
            .filter { displayable.contains($0["type"]?.string ?? "") }
            .compactMap { $0["id"]?.string }
            .prefix(8)
        var existing: [String: PageRecord] = [:]
        let target: String? = dataSourceID
        let rows = (try? context.fetch(FetchDescriptor<PageRecord>(predicate: #Predicate { $0.parentID == target }))) ?? []
        for row in rows { existing[row.notionID] = row }
        if let current = record(dataSourceID) { existing[dataSourceID] = current }
        if let item = NotionItem(schema) { upsert(item, into: &existing) }

        var cursor: String?
        var fetched = 0
        var changed: [String] = []
        repeat {
            let page = try await client.queryDataSource(dataSourceID, propertyIDs: Array(propertyIDs), cursor: cursor)
            for json in page.results {
                guard let item = NotionItem(json) else { continue }
                let (record, didChange) = upsert(item, into: &existing)
                if let properties = item.properties { record.propertiesJSON = properties.encoded() }
                if didChange { changed.append(item.id) }
                fetched += 1
            }
            cursor = page.hasMore ? page.nextCursor : nil
            try context.save()
        } while cursor != nil && fetched < 500
        await reindexTitles(changed)
    }

    /// child_database 區塊的 ID 是資料庫 ID；找出它的資料來源
    func dataSourceID(forDatabase databaseID: String) async -> String? {
        let target: String? = databaseID
        let descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.kindRaw == "dataSource" && $0.databaseID == target })
        if let found = try? context.fetch(descriptor).first { return found.notionID }
        guard let client, let json = try? await client.database(databaseID),
              let first = json["data_sources"]?.array?.first?["id"]?.string else { return nil }
        return NotionID.normalize(first)
    }

    // MARK: - 預先下載、索引

    private func prefetchHotPages(changed: Set<String>) {
        let weekAgo = Date.now.addingTimeInterval(-7 * 86_400)
        let descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.kindRaw == "page" })
        guard let pages = try? context.fetch(descriptor) else { return }
        let hot = pages.filter { page in
            let wanted = page.isFavorite || (page.lastViewedAt ?? .distantPast) > weekAgo || page.lastEditedTime > weekAgo
            let stale = page.contentEditedTime != page.lastEditedTime
            return wanted && (stale || changed.contains(page.notionID))
        }
        .sorted { $0.lastEditedTime > $1.lastEditedTime }
        .prefix(25)
        .map(\.notionID)
        guard !hot.isEmpty else { return }
        Task { [weak self] in
            for id in hot {
                guard let self, !Task.isCancelled else { return }
                self.loadContent(id)
                await self.waitForContent(id)
            }
        }
    }

    private func reindexTitles(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        let set = Set(ids)
        let pages = ((try? context.fetch(FetchDescriptor<PageRecord>())) ?? []).filter { set.contains($0.notionID) }
        await reindex(pages)
    }

    func reindex(_ pages: [PageRecord]) async {
        let directory = PageDirectory(context: context)
        let excluded = pages.filter(\.isExcluded).map(\.notionID)
        let included = pages.filter { !$0.isExcluded }
        let docs = included.map { page in
            SearchDocument(pageID: page.notionID, title: page.title, path: directory.path(of: page),
                           body: page.plainText ?? "", lastEdited: page.lastEditedTime, kind: page.kind)
        }
        let samples = Set(included.filter(\.isSample).map(\.notionID))
        await search.update(docs, spotlight: docs.filter { !samples.contains($0.pageID) })
        await search.remove(excluded)
    }

    /// 重建整個索引（設定裡的按鈕、切換系統搜尋時）
    func rebuildIndex() async {
        await search.removeAll()
        let pages = (try? context.fetch(FetchDescriptor<PageRecord>())) ?? []
        for chunk in stride(from: 0, to: pages.count, by: 200) {
            await reindex(Array(pages[chunk..<min(chunk + 200, pages.count)]))
        }
    }
}
