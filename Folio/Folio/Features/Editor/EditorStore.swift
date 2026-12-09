import Foundation
import SwiftData

/// 一頁的編輯狀態。畫面上的每個修改先改本機（馬上看得到），停下來約 0.6 秒再交給 Outbox 送出。
///
/// - 只編輯文字類區塊；圖片、表格、子頁面、App 不認得的區塊原樣顯示、不能改，也不會被改到
/// - Enter：在游標處切成兩個區塊；在區塊開頭按刪除：清單、標題、引用先變回一般文字，一般文字再和上一個區塊合併
/// - 刪除可以復原（Notion 也是移到垃圾桶）
/// - Notion API 不能搬移區塊，也不能直接改類型：「轉換成」是建立新區塊、刪掉舊的
@MainActor
@Observable
final class EditorStore {
    struct Row: Identifiable, Equatable {
        let id: UUID
        var blockID: String
        var parentID: String?
        var type: String
        var depth: Int
        var text: RichText
        var checked: Bool
        var number: Int = 0
        var hasChildren: Bool
        /// 不能在 App 裡編輯的區塊：用閱讀畫面原樣顯示
        var locked: NoteBlock?
        /// 程式改了文字（切開、合併）時加 1，輸入框才知道要換掉內容；打字不會加
        var revision: Int = 0

        var isEditable: Bool { locked == nil }
    }

    struct FocusRequest: Equatable {
        var row: UUID
        var offset: Int
        var token = UUID()
    }

    struct DeletedBlock {
        var blockID: String
        var parentBlockID: String?
        var order: Int
        var depth: Int
        var type: String
        var hasChildren: Bool
        var raw: Data
        /// 新增後還沒送到 Notion 就刪掉了：復原時要重新新增
        var wasUnsent: Bool
        var preview: String
    }

    private(set) var pageID: String
    private(set) var rows: [Row] = []
    var focus: FocusRequest?
    private(set) var focusedRow: UUID?
    private(set) var lastDeleted: DeletedBlock?
    let isSample: Bool

    private let context: ModelContext
    private let outbox: Outbox
    private let sync: SyncEngine
    @ObservationIgnored private var keys: [String: UUID] = [:]
    @ObservationIgnored private var drafts: [UUID: String] = [:]
    @ObservationIgnored private var cursor: [UUID: Int] = [:]
    @ObservationIgnored private var titleDraft: String?
    @ObservationIgnored private var commitTask: Task<Void, Never>?

    init(page: PageRecord, context: ModelContext, outbox: Outbox, sync: SyncEngine) {
        pageID = page.notionID
        isSample = page.isSample
        self.context = context
        self.outbox = outbox
        self.sync = sync
        load()
    }

    /// 寫進 Notion 的修改要不要排進佇列（示範資料只改本機）
    private var sends: Bool { !isSample }

    // MARK: - 載入

    func load() {
        refreshIDs()
        let id = pageID
        let records = (try? context.fetch(FetchDescriptor<BlockRecord>(predicate: #Predicate { $0.pageID == id }))) ?? []
        var byParent: [String: [BlockRecord]] = [:]
        for record in records { byParent[record.parentBlockID ?? "", default: []].append(record) }
        for key in byParent.keys { byParent[key]?.sort { $0.order < $1.order } }

        let tree = BlockTree.build(records.map { BlockTree.Row(blockID: $0.blockID, parentBlockID: $0.parentBlockID, order: $0.order, raw: $0.raw) })
        var notes: [String: NoteBlock] = [:]
        func index(_ blocks: [NoteBlock]) {
            for block in blocks {
                notes[block.id] = block
                index(block.children)
            }
        }
        index(tree)

        var result: [Row] = []
        func walk(_ parent: String?, depth: Int) {
            for record in byParent[parent ?? ""] ?? [] {
                if BlockWrite.transparentTypes.contains(record.type) {
                    walk(record.blockID, depth: depth)
                    continue
                }
                guard let raw = JSONValue.decode(record.raw) else { continue }
                if BlockWrite.isEditable(record.type) {
                    let children = byParent[record.blockID] ?? []
                    result.append(Row(id: key(for: record.blockID), blockID: record.blockID, parentID: record.parentBlockID,
                                      type: record.type, depth: depth, text: BlockWrite.richText(raw), checked: BlockWrite.checked(raw),
                                      hasChildren: !children.isEmpty || record.hasChildren))
                    walk(record.blockID, depth: depth + 1)
                } else {
                    result.append(Row(id: key(for: record.blockID), blockID: record.blockID, parentID: record.parentBlockID,
                                      type: record.type, depth: depth, text: .empty, checked: false,
                                      hasChildren: record.hasChildren, locked: notes[record.blockID] ?? NoteBlock(json: raw)))
                }
            }
        }
        walk(nil, depth: 0)
        rows = result
        renumber()
    }

    private func key(for blockID: String) -> UUID {
        if let existing = keys[blockID] { return existing }
        let new = UUID()
        keys[blockID] = new
        return new
    }

    /// 送出後暫時 ID 換成正式 ID：跟著換，畫面上的列不重建（鍵盤不會收起來）
    private func refreshIDs() {
        pageID = outbox.resolve(pageID)
        for index in rows.indices {
            let resolved = outbox.resolve(rows[index].blockID)
            if resolved != rows[index].blockID {
                keys[resolved] = rows[index].id
                rows[index].blockID = resolved
            }
            if let parent = rows[index].parentID { rows[index].parentID = outbox.resolve(parent) }
        }
    }

    private func renumber() {
        var last: [String: Int] = [:]
        for index in rows.indices {
            let parent = rows[index].parentID ?? ""
            if rows[index].type == "numbered_list_item" {
                if let previous = last[parent], rows[previous].type == "numbered_list_item", rows[previous].depth == rows[index].depth {
                    rows[index].number = rows[previous].number + 1
                } else {
                    rows[index].number = 1
                }
            }
            last[parent] = index
        }
    }

    // MARK: - 打字

    func textChanged(_ row: UUID, to text: String) {
        drafts[row] = text
        scheduleCommit()
    }

    func titleChanged(_ text: String) {
        titleDraft = text
        scheduleCommit()
    }

    func didFocus(_ row: UUID?) { focusedRow = row }

    func cursorMoved(_ row: UUID, to offset: Int) { cursor[row] = offset }

    private func scheduleCommit() {
        commitTask?.cancel()
        commitTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.commitDrafts()
        }
    }

    /// 把還沒存的輸入寫進本機並排進佇列（離開畫面、切到背景、按完成時也會呼叫）
    func commitDrafts() {
        commitTask?.cancel()
        refreshIDs()
        if let title = titleDraft {
            titleDraft = nil
            commitTitle(title)
        }
        let pending = drafts
        drafts.removeAll()
        for (row, text) in pending {
            guard let index = index(of: row) else { continue }
            let rich = RichTextEditing.apply(rows[index].text, newText: text)
            guard rich != rows[index].text else { continue }
            rows[index].text = rich
            write(index)
        }
    }

    private func index(of row: UUID) -> Int? { rows.firstIndex { $0.id == row } }

    private func record(_ blockID: String) -> BlockRecord? {
        let page = pageID
        var descriptor = FetchDescriptor<BlockRecord>(predicate: #Predicate { $0.blockID == blockID && $0.pageID == page })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func pageRecord() -> PageRecord? {
        let id = pageID
        var descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.notionID == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// 第 index 列的文字／勾選寫回本機，並排進佇列
    private func write(_ index: Int) {
        let row = rows[index]
        guard let record = record(row.blockID), let raw = JSONValue.decode(record.raw) else { return }
        let newRaw = BlockWrite.localRaw(updating: raw, rich: row.text, checked: row.checked)
        record.raw = newRaw.encoded()
        record.lastEditedTime = .now
        if sends { outbox.enqueueUpdate(record: record, oldRaw: raw, newRaw: newRaw) }
        try? context.save()
        sync.contentDidChange(pageID)
    }

    private func commitTitle(_ title: String) {
        guard let page = pageRecord(), page.title != title else { return }
        var properties = page.properties
        let name = PropertyCodec.titlePropertyName(properties)
        let old = page.propertiesJSON
        var read = PropertyCodec.titleRead(title).object ?? [:]
        if let id = properties[name]?["id"] { read["id"] = id }
        properties[name] = .object(read)
        page.propertiesJSON = JSONValue.object(properties).encoded()
        page.title = title
        if sends {
            let write = PropertyCodec.titleWrite(title)
            outbox.enqueueProperties(pageID: pageID, write: [name: write], oldProperties: old, summary: "改標題：\(title.isEmpty ? "未命名" : title)")
        }
        try? context.save()
        Task { await sync.reindex([page]) }
    }

    // MARK: - 區塊操作

    /// Enter：在 offset 切開。空的清單項目按 Enter 變回一般文字（跟 Notion 一樣）
    func split(_ rowID: UUID, text: String, at offset: Int) {
        drafts[rowID] = text
        commitDrafts()
        guard let index = index(of: rowID) else { return }
        let row = rows[index]
        if row.text.isEmpty, row.type != "paragraph", BlockWrite.creatableTypes.contains(row.type), !row.hasChildren {
            turnInto(rowID, type: "paragraph", focusOffset: 0)
            return
        }
        let count = RichTextEditing.characterCount(row.text)
        // 在開頭按 Enter：在上面插一個空白段落，文字和區塊都不動
        if offset == 0, count > 0 {
            _ = insertBlock(before: index, type: "paragraph", rich: .empty)
            return
        }
        let (left, right) = RichTextEditing.split(row.text, at: offset)
        if left != row.text {
            rows[index].text = left
            rows[index].revision += 1
            write(index)
        }
        let type = BlockWrite.continues(row.type) ? row.type : "paragraph"
        if let newRow = insertBlock(after: index, type: type, rich: right) {
            focus = FocusRequest(row: newRow, offset: 0)
        }
    }

    /// 在區塊開頭按刪除
    func backspaceAtStart(_ rowID: UUID, text: String) {
        drafts[rowID] = text
        commitDrafts()
        guard let index = index(of: rowID) else { return }
        let row = rows[index]
        if row.type != "paragraph", BlockWrite.creatableTypes.contains(row.type), !row.hasChildren {
            turnInto(rowID, type: "paragraph", focusOffset: 0)
            return
        }
        guard let previous = (0..<index).reversed().first(where: { rows[$0].isEditable }) else { return }
        let previousID = rows[previous].id
        let previousLength = RichTextEditing.characterCount(rows[previous].text)
        if row.text.isEmpty, !row.hasChildren {
            removeBlock(at: index, undoable: false)
            focus = FocusRequest(row: previousID, offset: previousLength)
            return
        }
        // 合併：上一個區塊就在正上方、兩個都沒有子區塊
        guard previous == index - 1, !rows[previous].hasChildren, !row.hasChildren else { return }
        rows[previous].text = RichTextEditing.concat(rows[previous].text, row.text)
        rows[previous].revision += 1
        write(previous)
        removeBlock(at: index, undoable: false)
        focus = FocusRequest(row: previousID, offset: previousLength)
    }

    func toggleChecked(_ rowID: UUID) {
        commitDrafts()
        guard let index = index(of: rowID), rows[index].type == "to_do" else { return }
        rows[index].checked.toggle()
        write(index)
    }

    /// 轉換類型：建立新區塊、刪掉舊的（Notion API 不能直接改類型）。有子區塊的不轉，免得子區塊被一起刪掉
    func turnInto(_ rowID: UUID, type: String, focusOffset: Int? = nil) {
        commitDrafts()
        guard let index = index(of: rowID), rows[index].isEditable, !rows[index].hasChildren, rows[index].type != type else { return }
        let row = rows[index]
        guard let newRow = insertBlock(after: index, type: type, rich: row.text) else { return }
        removeBlock(at: index, undoable: false)
        let offset = focusOffset ?? cursor[rowID] ?? RichTextEditing.characterCount(row.text)
        focus = FocusRequest(row: newRow, offset: offset)
    }

    func canTurnInto(_ rowID: UUID?) -> Bool {
        guard let rowID, let index = index(of: rowID) else { return false }
        return rows[index].isEditable && !rows[index].hasChildren
    }

    func delete(_ rowID: UUID) {
        commitDrafts()
        guard let index = index(of: rowID) else { return }
        let previous = (0..<index).reversed().first(where: { rows[$0].isEditable })
        let previousID = previous.map { rows[$0].id }
        let previousLength = previous.map { RichTextEditing.characterCount(rows[$0].text) } ?? 0
        removeBlock(at: index, undoable: true)
        if let previousID { focus = FocusRequest(row: previousID, offset: previousLength) }
    }

    /// 在最後加一個段落（空白頁、或點了下面的「新增」）
    func appendParagraph() {
        commitDrafts()
        if let last = rows.last, last.isEditable, last.text.isEmpty, last.depth == 0 {
            focus = FocusRequest(row: last.id, offset: 0)
            return
        }
        let page = pageID
        let top = (try? context.fetch(FetchDescriptor<BlockRecord>(predicate: #Predicate { $0.pageID == page }))) ?? []
        let order = (top.filter { $0.parentBlockID == nil }.map(\.order).max() ?? -1) + 1
        let row = createBlock(parent: nil, order: order, depth: 0, rowDepth: 0, type: "paragraph", rich: .empty, anchor: nil)
        rows.append(row)
        renumber()
        focus = FocusRequest(row: row.id, offset: 0)
    }

    func undoDelete() {
        guard let deleted = lastDeleted else { return }
        lastDeleted = nil
        refreshIDs()
        let parent = deleted.parentBlockID.map { outbox.resolve($0) }
        if deleted.wasUnsent {
            // 沒送出過：重新新增一次
            let raw = JSONValue.decode(deleted.raw) ?? .null
            let previous = siblings(parent).filter { $0.order < deleted.order }.max { $0.order < $1.order }
            shiftSiblings(parent: parent, from: deleted.order)
            _ = createBlock(parent: parent, order: deleted.order, depth: deleted.depth, rowDepth: 0, type: deleted.type,
                            rich: BlockWrite.richText(raw), checked: BlockWrite.checked(raw),
                            anchor: previous?.blockID ?? Outbox.startAnchor)
        } else {
            shiftSiblings(parent: parent, from: deleted.order)
            let record = BlockRecord(blockID: deleted.blockID, pageID: pageID, parentBlockID: parent, order: deleted.order,
                                     depth: deleted.depth, type: deleted.type, hasChildren: deleted.hasChildren,
                                     raw: deleted.raw, lastEditedTime: .now)
            context.insert(record)
            if sends { outbox.enqueueRestore(blockID: deleted.blockID, pageID: pageID, raw: deleted.raw) }
            try? context.save()
            sync.contentDidChange(pageID)
        }
        load()
    }

    func dismissUndo() { lastDeleted = nil }

    // MARK: - 內部

    private func siblings(_ parent: String?) -> [BlockRecord] {
        let page = pageID
        let all = (try? context.fetch(FetchDescriptor<BlockRecord>(predicate: #Predicate { $0.pageID == page }))) ?? []
        return all.filter { $0.parentBlockID == parent }
    }

    private func shiftSiblings(parent: String?, from order: Int) {
        for sibling in siblings(parent) where sibling.order >= order { sibling.order += 1 }
    }

    /// 第 index 列和它的子區塊之後的位置
    private func endOfSubtree(_ index: Int) -> Int {
        var end = index + 1
        while end < rows.count, rows[end].depth > rows[index].depth { end += 1 }
        return end
    }

    /// 在第 index 列（同一層）後面插入新區塊，回傳新列的 ID
    private func insertBlock(after index: Int, type: String, rich: RichText, checked: Bool = false) -> UUID? {
        let anchor = rows[index]
        guard let anchorRecord = record(anchor.blockID) else { return nil }
        let order = anchorRecord.order + 1
        shiftSiblings(parent: anchorRecord.parentBlockID, from: order)
        let row = createBlock(parent: anchorRecord.parentBlockID, order: order, depth: anchorRecord.depth, rowDepth: anchor.depth,
                              type: type, rich: rich, checked: checked, anchor: anchor.blockID)
        rows.insert(row, at: endOfSubtree(index))
        renumber()
        return row.id
    }

    /// 在第 index 列（同一層）前面插入新區塊
    private func insertBlock(before index: Int, type: String, rich: RichText) -> UUID? {
        let target = rows[index]
        guard let targetRecord = record(target.blockID) else { return nil }
        let order = targetRecord.order
        let previous = siblings(targetRecord.parentBlockID).filter { $0.order < order }.max { $0.order < $1.order }
        shiftSiblings(parent: targetRecord.parentBlockID, from: order)
        let row = createBlock(parent: targetRecord.parentBlockID, order: order, depth: targetRecord.depth, rowDepth: target.depth,
                              type: type, rich: rich, anchor: previous?.blockID ?? Outbox.startAnchor)
        rows.insert(row, at: index)
        renumber()
        return row.id
    }

    /// 建立本機區塊（暫時 ID）並排進佇列。anchor：nil＝放最後、Outbox.startAnchor＝放最前面
    private func createBlock(parent: String?, order: Int, depth: Int, rowDepth: Int, type: String,
                             rich: RichText, checked: Bool = false, anchor: String?) -> Row {
        let localID = NotionID.makeLocal()
        let raw = BlockWrite.newLocalRaw(id: localID, type: type, rich: rich, checked: checked)
        let record = BlockRecord(blockID: localID, pageID: pageID, parentBlockID: parent, order: order, depth: depth,
                                 type: type, hasChildren: false, raw: raw.encoded(), lastEditedTime: .now)
        context.insert(record)
        if sends { outbox.enqueueAppend(record: record, raw: raw, parentID: parent ?? pageID, anchorID: anchor) }
        try? context.save()
        sync.contentDidChange(pageID)
        return Row(id: key(for: localID), blockID: localID, parentID: parent, type: type, depth: rowDepth,
                   text: rich, checked: checked, hasChildren: false)
    }

    /// 刪掉第 index 列（連同子區塊；Notion 也會把子區塊一起移到垃圾桶）
    private func removeBlock(at index: Int, undoable: Bool) {
        let row = rows[index]
        let end = endOfSubtree(index)
        guard let record = record(row.blockID) else {
            rows.removeSubrange(index..<end)
            renumber()
            return
        }
        var deleted = DeletedBlock(blockID: record.blockID, parentBlockID: record.parentBlockID, order: record.order,
                                   depth: record.depth, type: record.type, hasChildren: record.hasChildren, raw: record.raw,
                                   wasUnsent: false, preview: row.text.plain)
        if sends { deleted.wasUnsent = outbox.enqueueTrash(record: record) == .cancelledUnsent }
        for child in rows[(index + 1)..<end] {
            if let childRecord = self.record(child.blockID) { context.delete(childRecord) }
        }
        context.delete(record)
        try? context.save()
        rows.removeSubrange(index..<end)
        renumber()
        if undoable { lastDeleted = deleted }
        sync.contentDidChange(pageID)
    }

    // MARK: - 閱讀模式直接勾待辦

    static func toggleTodo(blockID: String, page: PageRecord, context: ModelContext, outbox: Outbox, sync: SyncEngine) {
        let pageID = page.notionID
        var descriptor = FetchDescriptor<BlockRecord>(predicate: #Predicate { $0.blockID == blockID && $0.pageID == pageID })
        descriptor.fetchLimit = 1
        guard let record = try? context.fetch(descriptor).first, let raw = JSONValue.decode(record.raw), record.type == "to_do" else { return }
        let newRaw = BlockWrite.localRaw(updating: raw, rich: BlockWrite.richText(raw), checked: !BlockWrite.checked(raw))
        record.raw = newRaw.encoded()
        record.lastEditedTime = .now
        if !page.isSample { outbox.enqueueUpdate(record: record, oldRaw: raw, newRaw: newRaw) }
        try? context.save()
        sync.contentDidChange(pageID, delay: .milliseconds(300))
    }
}
