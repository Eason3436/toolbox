import Foundation
import SwiftData

/// 衝突：Notion 上的內容在修改之後被別人（或別台裝置）改過
private struct ConflictError: Error {
    let remote: JSONValue
}

/// 離線修改佇列。畫面上的修改先寫進本機（樂觀更新），再排進這裡，照順序一筆一筆送到 Notion。
///
/// - 同一頁的修改照建立順序送；某一筆卡住（衝突、被拒絕）時，同一頁後面的修改先等
/// - 連續打字只會留一筆待送的修改（合併），停下來約 0.8 秒才送
/// - 改區塊前先讀 Notion 上的版本：跟修改前不一樣就是衝突，交給使用者決定，不直接覆蓋
/// - 送出後沒收到回應（逾時、5xx）不盲目重送，下次先查證有沒有寫進去
/// - 新區塊、新頁面先用暫時 ID，Notion 回傳正式 ID 後把本機資料和後面的修改一起換掉
@MainActor
@Observable
final class Outbox {
    private(set) var pendingCount = 0
    /// 需要使用者處理的（衝突、被拒絕）
    private(set) var attentionCount = 0
    private(set) var isSending = false
    /// 有修改還沒送完的頁面
    private(set) var pagesWithChanges: Set<String> = []
    /// 暫時 ID → Notion 的正式 ID
    private(set) var resolvedIDs: [String: String] = [:]
    /// 最近一次送不出去的原因（離線、限流）
    private(set) var waitingReason: String?

    /// 某頁的修改都送完了（同步引擎會重新抓一次確認）
    @ObservationIgnored var onPageSettled: ((String) -> Void)?
    /// 本機內容因為衝突處理、捨棄修改而改變（要重算全文、索引）
    @ObservationIgnored var onContentChanged: ((String) -> Void)?
    /// 暫時 ID 換成正式 ID
    @ObservationIgnored var onIDResolved: ((String, String) -> Void)?

    /// 新增區塊的 anchorID 是這個值時，放在上層的最前面
    static let startAnchor = "start"

    private let context: ModelContext
    @ObservationIgnored private var inFlight: String?
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var rerun = false

    init(context: ModelContext) {
        self.context = context
        refreshCounts()
    }

    // MARK: - 查詢

    func operations() -> [PendingOperation] {
        let descriptor = FetchDescriptor<PendingOperation>(sortBy: [SortDescriptor(\.createdAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    func hasChanges(_ pageID: String) -> Bool { pagesWithChanges.contains(pageID) }

    /// 暫時 ID 送出後的正式 ID（還沒送出就回傳原本的）
    func resolve(_ id: String) -> String {
        var current = id
        var hops = 0
        while let next = resolvedIDs[current], next != current, hops < 8 {
            current = next
            hops += 1
        }
        return current
    }

    func refreshCounts() {
        let ops = operations()
        pendingCount = ops.count
        attentionCount = ops.filter(\.needsAttention).count
        pagesWithChanges = Set(ops.map(\.pageID))
        if ops.isEmpty { waitingReason = nil }
    }

    private func save() {
        try? context.save()
        refreshCounts()
    }

    /// 可以合併新修改的那一筆：沒在送、也不是「結果不確定」（那筆要先查證）
    private func mergeable(_ op: PendingOperation) -> Bool {
        op.opID != inFlight && op.state != .uncertain
    }

    // MARK: - 排入修改

    /// 改區塊文字或勾選。oldRaw 是修改前的樣子（偵測衝突用）
    func enqueueUpdate(record: BlockRecord, oldRaw: JSONValue, newRaw: JSONValue) {
        let target = record.blockID
        let ops = operations()
        // 還沒送出的新區塊：直接改新增的內容，不另外送一次修改
        if NotionID.isLocal(target),
           let append = ops.first(where: { $0.kind == .appendBlock && $0.targetID == target && mergeable($0) }) {
            append.payload = BlockWrite.newBlock(fromLocal: newRaw).encoded()
            append.intendedFingerprint = BlockWrite.fingerprint(newRaw)
            append.summary = "新增：" + Self.preview(newRaw)
            save()
            schedule()
            return
        }
        let type = newRaw["type"]?.string ?? record.type
        let payload = BlockWrite.updatePayload(type: type, rich: BlockWrite.richText(newRaw), checked: BlockWrite.checked(newRaw))
        if let existing = ops.first(where: { $0.kind == .updateBlock && $0.targetID == target && mergeable($0) }) {
            existing.payload = payload.encoded()
            existing.intendedFingerprint = BlockWrite.fingerprint(newRaw)
            existing.summary = "修改：" + Self.preview(newRaw)
            save()
            schedule()
            return
        }
        let op = PendingOperation(kind: .updateBlock, pageID: record.pageID, targetID: target, payload: payload,
                                  summary: "修改：" + Self.preview(newRaw))
        op.baseJSON = oldRaw.encoded()
        op.baseFingerprint = BlockWrite.fingerprint(oldRaw)
        op.intendedFingerprint = BlockWrite.fingerprint(newRaw)
        insert(op)
    }

    /// 新增區塊（record 是已經放進本機、用暫時 ID 的區塊）
    func enqueueAppend(record: BlockRecord, raw: JSONValue, parentID: String, anchorID: String?) {
        let op = PendingOperation(kind: .appendBlock, pageID: record.pageID, targetID: record.blockID,
                                  payload: BlockWrite.newBlock(fromLocal: raw), summary: "新增：" + Self.preview(raw))
        op.parentID = parentID
        op.anchorID = anchorID
        op.intendedFingerprint = BlockWrite.fingerprint(raw)
        insert(op)
    }

    enum TrashResult {
        /// 排進佇列，之後送到 Notion
        case queued
        /// 是還沒送出的新區塊：直接取消新增，不用送任何東西
        case cancelledUnsent
    }

    @discardableResult
    func enqueueTrash(record: BlockRecord) -> TrashResult {
        let target = record.blockID
        let ops = operations()
        if NotionID.isLocal(target),
           let append = ops.first(where: { $0.kind == .appendBlock && $0.targetID == target && mergeable($0) }) {
            // 接在它後面的新區塊改接到它原本的位置
            for op in ops where op.anchorID == target { op.anchorID = append.anchorID }
            for op in ops where op.targetID == target { context.delete(op) }
            save()
            return .cancelledUnsent
        }
        let raw = JSONValue.decode(record.raw) ?? .null
        let snapshot = JSONValue.object([
            "parent": record.parentBlockID.map { JSONValue.string($0) } ?? JSONValue.null,
            "order": .number(Double(record.order)),
            "depth": .number(Double(record.depth)),
            "hasChildren": .bool(record.hasChildren),
        ])
        let op = PendingOperation(kind: .trashBlock, pageID: record.pageID, targetID: target, payload: snapshot,
                                  summary: "刪除：" + Self.preview(raw))
        op.baseJSON = record.raw
        insert(op)
        return .queued
    }

    /// 復原剛刪掉的區塊：刪除還沒送出就直接取消
    func enqueueRestore(blockID: String, pageID: String, raw: Data) {
        if let trash = operations().first(where: { $0.kind == .trashBlock && $0.targetID == blockID && mergeable($0) && $0.state == .pending }) {
            context.delete(trash)
            save()
            return
        }
        let op = PendingOperation(kind: .restoreBlock, pageID: pageID, targetID: blockID, payload: .object([:]), summary: "復原刪除的區塊")
        op.baseJSON = raw
        insert(op)
    }

    /// 改頁面屬性。write 是「屬性名稱 → Notion 寫入格式」；oldProperties 是修改前的屬性（捨棄時還原）
    func enqueueProperties(pageID: String, write: [String: JSONValue], oldProperties: Data?, summary: String) {
        let ops = operations()
        // 還沒建立的新頁面：直接改建立時要送的屬性
        if NotionID.isLocal(pageID),
           let create = ops.first(where: { $0.kind == .createPage && $0.targetID == pageID && mergeable($0) }) {
            var body = create.payloadJSON.object ?? [:]
            var properties = body["properties"]?.object ?? [:]
            for (key, value) in write { properties[key] = value }
            body["properties"] = .object(properties)
            create.payload = JSONValue.object(body).encoded()
            save()
            schedule()
            return
        }
        if let existing = ops.first(where: { $0.kind == .updateProperties && $0.targetID == pageID && mergeable($0) }) {
            var properties = existing.payloadJSON.object ?? [:]
            for (key, value) in write { properties[key] = value }
            existing.payload = JSONValue.object(properties).encoded()
            existing.summary = summary
            save()
            schedule()
            return
        }
        let op = PendingOperation(kind: .updateProperties, pageID: pageID, targetID: pageID, payload: .object(write), summary: summary)
        op.baseJSON = oldProperties
        insert(op)
    }

    /// 新增頁面。body 是 POST /pages 的內容（parent、properties、children）
    func enqueueCreatePage(localID: String, body: JSONValue, parentID: String?, summary: String) {
        let op = PendingOperation(kind: .createPage, pageID: localID, targetID: localID, payload: body, summary: summary)
        op.parentID = parentID
        insert(op)
    }

    private func insert(_ op: PendingOperation) {
        context.insert(op)
        save()
        schedule()
    }

    // MARK: - 送出

    /// 停下來一會兒再送（連續打字不會每個字送一次）
    func schedule(after delay: Duration = .milliseconds(800)) {
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// 馬上開始送（回到前景、按「立即同步」）
    func flush() {
        guard NotionCredentials.isConnected, pendingCount > 0 else { return }
        if running != nil {
            rerun = true
            return
        }
        running = Task { [weak self] in
            await self?.process()
            guard let self else { return }
            self.running = nil
            if self.rerun {
                self.rerun = false
                self.flush()
            }
        }
    }

    private enum Outcome {
        /// 繼續下一筆
        case next
        /// 先停下（離線、限流），稍後再試
        case stop
    }

    private func process() async {
        guard let client = NotionClient.stored() else { return }
        isSending = true
        var touched = Set<String>()
        defer {
            isSending = false
            inFlight = nil
            refreshCounts()
            for page in touched.map({ resolve($0) }) where !pagesWithChanges.contains(page) {
                onPageSettled?(page)
            }
        }
        while !Task.isCancelled {
            guard let op = nextOperation() else { break }
            touched.insert(op.pageID)
            inFlight = op.opID
            let outcome = await run(op, client: client)
            inFlight = nil
            if case .stop = outcome {
                schedule(after: .seconds(30))
                return
            }
            waitingReason = nil
        }
    }

    /// 下一筆可以送的：同一頁前面有卡住的就先跳過整頁；要等暫時 ID 換成正式 ID 的也先等
    private func nextOperation() -> PendingOperation? {
        var blocked = Set<String>()
        for op in operations() {
            if blocked.contains(op.pageID) { continue }
            if op.needsAttention || waitsForLocalID(op) {
                blocked.insert(op.pageID)
                continue
            }
            return op
        }
        return nil
    }

    private func waitsForLocalID(_ op: PendingOperation) -> Bool {
        switch op.kind {
        case .appendBlock, .createPage:
            return NotionID.isLocal(op.parentID) || NotionID.isLocal(op.anchorID)
        default:
            return NotionID.isLocal(op.targetID)
        }
    }

    private func run(_ op: PendingOperation, client: NotionClient) async -> Outcome {
        do {
            switch op.kind {
            case .updateBlock: try await runUpdate(op, client: client)
            case .appendBlock: try await runAppend(op, client: client)
            case .trashBlock: try await runTrash(op, client: client)
            case .restoreBlock: _ = try await client.restoreBlock(op.targetID)
            case .updateProperties: try await runProperties(op, client: client)
            case .createPage: try await runCreate(op, client: client)
            }
            context.delete(op)
            save()
            return .next
        } catch let conflict as ConflictError {
            op.remoteJSON = conflict.remote.encoded()
            op.state = .conflict
            op.lastError = nil
            save()
            return .next
        } catch let error as NotionError {
            op.attempts += 1
            op.lastError = error.localizedDescription
            switch error {
            case .uncertain:
                // 查證幾次都還是不確定，交給使用者
                if op.attempts >= 4 {
                    op.state = .failed
                    save()
                    return .next
                }
                op.state = .uncertain
                save()
                waitingReason = error.localizedDescription
                return .stop
            case .network, .rateLimited, .server, .unauthorized, .missingToken:
                save()
                waitingReason = error.localizedDescription
                return .stop
            case .forbidden:
                op.state = .failed
                op.lastError = "整合沒有編輯權限。到 Notion 的整合設定勾選「更新內容」「插入內容」，再按重試。"
                save()
                return .next
            case .notFound:
                op.state = .failed
                op.lastError = "Notion 上找不到這個項目，可能已被刪除。"
                save()
                return .next
            case .validation, .decoding:
                op.state = .failed
                save()
                return .next
            }
        } catch is CancellationError {
            return .stop
        } catch {
            op.state = .failed
            op.lastError = error.localizedDescription
            save()
            return .next
        }
    }

    // MARK: - 各種修改

    private func runUpdate(_ op: PendingOperation, client: NotionClient) async throws {
        let remote = try await client.block(op.targetID)
        if remote["in_trash"]?.bool == true || remote["archived"]?.bool == true { throw NotionError.notFound }
        let remoteFingerprint = BlockWrite.fingerprint(remote)
        // Notion 上已經是想要的內容（上次其實有送到，或別處改成一樣）：不用再送
        if remoteFingerprint == op.intendedFingerprint {
            applyBlock(remote, for: op)
            return
        }
        if !op.force, let base = op.baseFingerprint, remoteFingerprint != base {
            throw ConflictError(remote: remote)
        }
        let updated = try await client.updateBlock(op.targetID, body: op.payloadJSON)
        applyBlock(updated, for: op)
    }

    private func runAppend(_ op: PendingOperation, client: NotionClient) async throws {
        let parent = op.parentID ?? op.pageID
        if op.state == .uncertain, let found = try await findAppended(op, parent: parent, client: client) {
            resolveBlock(local: op.targetID, json: found, op: op)
            return
        }
        let atStart = op.anchorID == Self.startAnchor
        let created = try await client.appendChildren(parent, children: [op.payloadJSON], after: atStart ? nil : op.anchorID, atStart: atStart)
        let match = created.first { json in
            BlockWrite.fingerprint(json) == op.intendedFingerprint && blockRecord(Self.id(json)) == nil
        } ?? (created.count == 1 ? created.first : nil)
        // 有寫進去但認不出是哪一個：當成不確定，下次查證，不重複新增
        guard let match else { throw NotionError.uncertain }
        resolveBlock(local: op.targetID, json: match, op: op)
    }

    /// 查證：上次新增有沒有寫進去（在 anchor 後面找同樣內容、剛建立、本機還不認得的區塊）
    private func findAppended(_ op: PendingOperation, parent: String, client: NotionClient) async throws -> JSONValue? {
        var siblings: [JSONValue] = []
        var cursor: String?
        repeat {
            let page = try await client.blockChildren(parent, cursor: cursor)
            siblings.append(contentsOf: page.results)
            cursor = page.hasMore ? page.nextCursor : nil
        } while cursor != nil && siblings.count < 3_000
        var start = 0
        if let anchor = op.anchorID, let index = siblings.firstIndex(where: { Self.id($0) == anchor }) {
            start = index + 1
        }
        let since = op.createdAt.addingTimeInterval(-300)
        return siblings[start...].first { json in
            BlockWrite.fingerprint(json) == op.intendedFingerprint
                && (NotionDate.parse(json["created_time"]?.string) ?? .distantPast) >= since
                && blockRecord(Self.id(json)) == nil
        }
    }

    private func runTrash(_ op: PendingOperation, client: NotionClient) async throws {
        if op.state == .uncertain {
            if let remote = try? await client.block(op.targetID),
               remote["in_trash"]?.bool == true || remote["archived"]?.bool == true {
                return
            }
        }
        do {
            _ = try await client.trashBlock(op.targetID)
        } catch NotionError.notFound {
            // 已經不在了：目的達成
        } catch NotionError.validation(let message) where message.localizedCaseInsensitiveContains("archived")
            || message.localizedCaseInsensitiveContains("trash") {
            // 已經在垃圾桶
        }
    }

    /// 屬性：設定成同樣的值不會有副作用，結果不確定時直接重送即可。同一個欄位以最後一次修改為準
    private func runProperties(_ op: PendingOperation, client: NotionClient) async throws {
        let updated = try await client.updatePage(op.targetID, properties: op.payloadJSON)
        applyPage(updated, for: op)
    }

    private func runCreate(_ op: PendingOperation, client: NotionClient) async throws {
        if op.state == .uncertain, let found = try await findCreatedPage(op, client: client) {
            resolvePage(local: op.targetID, json: found)
            return
        }
        let created = try await client.createPage(op.payloadJSON)
        resolvePage(local: op.targetID, json: created)
    }

    /// 查證：上次新增的頁面有沒有建立（同標題、剛建立、本機還不認得）
    private func findCreatedPage(_ op: PendingOperation, client: NotionClient) async throws -> JSONValue? {
        let body = op.payloadJSON
        let title = Self.title(ofWrite: body["properties"])
        let since = op.createdAt.addingTimeInterval(-300)
        if let dataSource = body["parent"]?["data_source_id"]?.string {
            let page = try await client.queryDataSource(NotionID.normalize(dataSource), propertyIDs: [], cursor: nil, pageSize: 25)
            return page.results.first { json in
                guard let item = NotionItem(json) else { return false }
                return item.title == title && (item.createdTime ?? .distantPast) >= since && pageRecord(item.id) == nil
            }
        }
        if let parent = body["parent"]?["page_id"]?.string {
            var cursor: String?
            repeat {
                let page = try await client.blockChildren(NotionID.normalize(parent), cursor: cursor)
                for json in page.results where json["type"]?.string == "child_page" {
                    let created = NotionDate.parse(json["created_time"]?.string) ?? .distantPast
                    let id = Self.id(json)
                    if json["child_page"]?["title"]?.string == title, created >= since, pageRecord(id) == nil {
                        return try await client.page(id)
                    }
                }
                cursor = page.hasMore ? page.nextCursor : nil
            } while cursor != nil
        }
        return nil
    }

    // MARK: - 套用 Notion 回傳的結果

    private func otherOperations(target: String, excluding op: PendingOperation) -> Bool {
        operations().contains { $0.targetID == target && $0.opID != op.opID }
    }

    /// 送出成功：用 Notion 的版本更新本機（後面還有修改在排隊就保留本機版本）
    private func applyBlock(_ json: JSONValue, for op: PendingOperation) {
        guard let record = blockRecord(op.targetID), !otherOperations(target: op.targetID, excluding: op) else { return }
        record.raw = json.encoded()
        record.lastEditedTime = NotionDate.parse(json["last_edited_time"]?.string)
        record.hasChildren = json["has_children"]?.bool ?? record.hasChildren
    }

    private func applyPage(_ json: JSONValue, for op: PendingOperation) {
        guard let item = NotionItem(json), let page = pageRecord(item.id) else { return }
        page.lastEditedTime = item.lastEditedTime
        page.url = item.url ?? page.url
        guard !otherOperations(target: op.targetID, excluding: op) else { return }
        if let properties = item.properties {
            page.propertiesJSON = SyncEngine.mergeProperties(old: page.propertiesJSON, new: properties)
        }
        page.title = item.title
    }

    private func resolveBlock(local: String, json: JSONValue, op: PendingOperation) {
        let real = Self.id(json)
        guard !real.isEmpty else { return }
        replaceID(local, with: real)
        if let record = blockRecord(real), !otherOperations(target: real, excluding: op) {
            record.raw = json.encoded()
            record.lastEditedTime = NotionDate.parse(json["last_edited_time"]?.string)
        }
    }

    private func resolvePage(local: String, json: JSONValue) {
        guard let item = NotionItem(json) else { return }
        replaceID(local, with: item.id)
        if let page = pageRecord(item.id) {
            page.url = item.url
            page.createdTime = item.createdTime
            page.lastEditedTime = item.lastEditedTime
            page.contentEditedTime = item.lastEditedTime
            if !operations().contains(where: { $0.targetID == item.id && $0.kind == .updateProperties }), let properties = item.properties {
                page.propertiesJSON = SyncEngine.mergeProperties(old: page.propertiesJSON, new: properties)
            }
        }
    }

    /// 暫時 ID → 正式 ID：區塊、頁面、排隊中的修改一起換
    private func replaceID(_ local: String, with real: String) {
        guard local != real else { return }
        resolvedIDs[local] = real
        let optionalLocal: String? = local
        let blocks = (try? context.fetch(FetchDescriptor<BlockRecord>(predicate: #Predicate {
            $0.blockID == local || $0.pageID == local || $0.parentBlockID == optionalLocal
        }))) ?? []
        for block in blocks {
            if block.blockID == local { block.blockID = real }
            if block.pageID == local { block.pageID = real }
            if block.parentBlockID == local { block.parentBlockID = real }
            block.key = block.pageID + "/" + block.blockID
        }
        if let page = pageRecord(local) {
            if let existing = pageRecord(real) {
                // 同步先抓到了正式的那頁：保留使用者狀態，刪掉暫時的
                existing.isFavorite = existing.isFavorite || page.isFavorite
                existing.favoriteOrder = max(existing.favoriteOrder, page.favoriteOrder)
                existing.lastViewedAt = [existing.lastViewedAt, page.lastViewedAt].compactMap { $0 }.max()
                existing.plainText = existing.plainText ?? page.plainText
                existing.contentHash = existing.contentHash ?? page.contentHash
                existing.contentFetchedAt = existing.contentFetchedAt ?? page.contentFetchedAt
                context.delete(page)
            } else {
                page.notionID = real
            }
        }
        let children = (try? context.fetch(FetchDescriptor<PageRecord>(predicate: #Predicate { $0.parentID == optionalLocal }))) ?? []
        for child in children { child.parentID = real }
        for op in operations() {
            if op.targetID == local { op.targetID = real }
            if op.pageID == local { op.pageID = real }
            if op.parentID == local { op.parentID = real }
            if op.anchorID == local { op.anchorID = real }
        }
        try? context.save()
        onIDResolved?(local, real)
    }

    // MARK: - 使用者處理衝突、失敗

    /// 用我的版本覆蓋 Notion
    func keepMine(_ op: PendingOperation) {
        op.force = true
        op.state = .pending
        op.remoteJSON = nil
        op.attempts = 0
        save()
        flush()
    }

    /// 放棄我的修改，改用 Notion 上的版本
    func useRemote(_ op: PendingOperation) {
        let page = op.pageID
        if op.kind == .updateBlock, let remote = op.remote, let record = blockRecord(op.targetID) {
            record.raw = remote.encoded()
            record.lastEditedTime = NotionDate.parse(remote["last_edited_time"]?.string)
        }
        context.delete(op)
        save()
        onContentChanged?(page)
        flush()
    }

    /// 兩個都留：區塊換成 Notion 的版本，我的版本放在下面一個新區塊
    func keepBoth(_ op: PendingOperation) {
        guard op.kind == .updateBlock, let remote = op.remote, let record = blockRecord(op.targetID),
              let mine = JSONValue.decode(record.raw) else { return }
        let page = op.pageID
        record.raw = remote.encoded()
        let type = BlockWrite.isEditable(remote["type"]?.string ?? "") ? (remote["type"]?.string ?? "paragraph") : "paragraph"
        let localID = NotionID.makeLocal()
        let raw = BlockWrite.newLocalRaw(id: localID, type: type, rich: BlockWrite.richText(mine), checked: BlockWrite.checked(mine))
        shiftSiblings(after: record)
        let copy = BlockRecord(blockID: localID, pageID: record.pageID, parentBlockID: record.parentBlockID, order: record.order + 1,
                               depth: record.depth, type: type, hasChildren: false, raw: raw.encoded(), lastEditedTime: .now)
        context.insert(copy)
        context.delete(op)
        enqueueAppend(record: copy, raw: raw, parentID: record.parentBlockID ?? record.pageID, anchorID: record.blockID)
        onContentChanged?(page)
    }

    func retry(_ op: PendingOperation) {
        op.state = .pending
        op.attempts = 0
        op.lastError = nil
        op.remoteJSON = nil
        save()
        flush()
    }

    /// 捨棄這筆修改，本機還原成修改前的樣子
    func discard(_ op: PendingOperation) {
        let page = op.pageID
        switch op.kind {
        case .updateBlock:
            if let record = blockRecord(op.targetID), let base = op.baseJSON { record.raw = base }
        case .appendBlock:
            let target = op.targetID
            for other in operations() where other.opID != op.opID {
                if other.anchorID == target { other.anchorID = op.anchorID }
                if other.targetID == target { context.delete(other) }
            }
            if let record = blockRecord(target) { context.delete(record) }
        case .trashBlock:
            if blockRecord(op.targetID) == nil, let base = op.baseJSON {
                let info = op.payloadJSON
                let record = BlockRecord(blockID: op.targetID, pageID: op.pageID, parentBlockID: info["parent"]?.string,
                                         order: info["order"]?.int ?? 0, depth: info["depth"]?.int ?? 0,
                                         type: JSONValue.decode(base)?["type"]?.string ?? "unsupported",
                                         hasChildren: info["hasChildren"]?.bool ?? false, raw: base, lastEditedTime: nil)
                shiftSiblings(atOrAfter: record.order, parent: record.parentBlockID, pageID: record.pageID)
                context.insert(record)
            }
        case .restoreBlock:
            if let record = blockRecord(op.targetID) { context.delete(record) }
        case .updateProperties:
            if let page = pageRecord(op.targetID), let base = op.baseJSON {
                page.propertiesJSON = base
                page.title = NotionItem.pageTitle(JSONValue.decode(base))
            }
        case .createPage:
            let target = op.targetID
            for other in operations() where other.pageID == target && other.opID != op.opID { context.delete(other) }
            try? context.delete(model: BlockRecord.self, where: #Predicate { $0.pageID == target })
            if let record = pageRecord(target) { context.delete(record) }
        }
        context.delete(op)
        save()
        onContentChanged?(page)
    }

    /// 中斷連線、清除快取時：全部丟掉
    func removeAll() {
        scheduled?.cancel()
        running?.cancel()
        running = nil
        try? context.delete(model: PendingOperation.self)
        resolvedIDs.removeAll()
        save()
    }

    // MARK: - 工具

    private func blockRecord(_ id: String) -> BlockRecord? {
        guard !id.isEmpty else { return nil }
        var descriptor = FetchDescriptor<BlockRecord>(predicate: #Predicate { $0.blockID == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func pageRecord(_ id: String) -> PageRecord? {
        guard !id.isEmpty else { return nil }
        var descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.notionID == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func shiftSiblings(after record: BlockRecord) {
        shiftSiblings(atOrAfter: record.order + 1, parent: record.parentBlockID, pageID: record.pageID)
    }

    private func shiftSiblings(atOrAfter order: Int, parent: String?, pageID: String) {
        let siblings = (try? context.fetch(FetchDescriptor<BlockRecord>(predicate: #Predicate { $0.pageID == pageID }))) ?? []
        for sibling in siblings where sibling.parentBlockID == parent && sibling.order >= order {
            sibling.order += 1
        }
    }

    static func id(_ json: JSONValue) -> String {
        NotionID.normalize(json["id"]?.string ?? "")
    }

    /// 寫入格式的標題（沒有 plain_text，從 text.content 拼）
    static func title(ofWrite properties: JSONValue?) -> String {
        for (_, value) in properties?.object ?? [:] {
            if let items = value["title"]?.array {
                return items.map { $0["text"]?["content"]?.string ?? $0["plain_text"]?.string ?? "" }.joined()
            }
        }
        return ""
    }

    static func preview(_ raw: JSONValue) -> String {
        let text = BlockWrite.richText(raw).plain.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "（空白）" }
        return text.count > 24 ? String(text.prefix(24)) + "⋯" : text
    }
}
