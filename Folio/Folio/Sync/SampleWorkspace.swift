import CryptoKit
import Foundation
import SwiftData

/// 示範資料：還沒連接 Notion 時讓人先看介面、試摘要與搜尋。連接後自動移除，不會跟真的資料混在一起。
/// 內容都是虛構的，不含任何個人資料。
@MainActor
enum SampleWorkspace {
    static func remove(from context: ModelContext) {
        let samples = (try? context.fetch(FetchDescriptor<PageRecord>(predicate: #Predicate { $0.isSample }))) ?? []
        for page in samples {
            let id = page.notionID
            try? context.delete(model: BlockRecord.self, where: #Predicate { $0.pageID == id })
            try? context.delete(model: SummaryRecord.self, where: #Predicate { $0.pageID == id })
            context.delete(page)
        }
        try? context.save()
    }

    static func installIfNeeded(into context: ModelContext) {
        guard !NotionCredentials.isConnected else { return }
        var descriptor = FetchDescriptor<PageRecord>()
        descriptor.fetchLimit = 1
        if let count = try? context.fetchCount(descriptor), count > 0 { return }
        install(into: context)
    }

    static func install(into context: ModelContext) {
        let now = Date.now
        func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }

        let school = page("school", "學校", "🏫", parent: nil, edited: ago(30))
        let notes = page("notes", "上課筆記", "📒", parent: school, edited: ago(2))
        let debate = page("debate", "辯論課筆記", "🗣️", parent: notes, edited: ago(2))
        let bio = page("bio", "生物：胺基酸與蛋白質", "🧬", parent: notes, edited: ago(26))
        let todos = page("todos", "學校待辦", "✅", parent: school, edited: ago(5), kind: .dataSource)
        todos.propertiesJSON = sampleSchema().encoded()
        let visits = page("visits", "大學參訪", "🎓", parent: nil, edited: ago(72))
        let projects = page("projects", "個人專案", "🛠️", parent: nil, edited: ago(120))
        let welcome = page("welcome", "歡迎使用 Folio", "👋", parent: nil, edited: ago(0.2))

        let rows: [(String, String, Double, String)] = [
            ("row1", "繳交英文作文", 1, "進行中"),
            ("row2", "化學小考：氧化還原", 3, "未開始"),
            ("row3", "辯論社稿件初稿", 6, "未開始"),
            ("row4", "生物學習單", -1, "完成"),
        ]
        var all = [school, notes, debate, bio, todos, visits, projects, welcome]
        for (id, title, days, status) in rows {
            let row = page(id, title, nil, parent: todos, edited: ago(4), parentKind: .dataSource)
            let due = Calendar.current.startOfDay(for: now.addingTimeInterval(days * 86_400))
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: due)
            let dueString = String(format: "%04d-%02d-%02d", parts.year ?? 2026, parts.month ?? 1, parts.day ?? 1)
            row.propertiesJSON = rowProperties(title: title, status: status, due: dueString).encoded()
            all.append(row)
        }
        for record in all { context.insert(record) }

        setContent(welcome, [
            p("這是示範資料，讓你在連接 Notion 前先看看閱讀、摘要和搜尋的樣子。"),
            callout("💡", "到「設定 › Notion」貼上 Internal Integration Token，並在 Notion 把要看的頁面分享給這個整合。連接後示範資料會自動移除。"),
            h(2, "可以試試"),
            bullet("打開「辯論課筆記」，點標題下面的「摘要」"),
            bullet("到搜尋輸入「胺基酸」或「反駁」"),
            bullet("在工作區長按頁面加入收藏"),
        ], context: context)

        setContent(debate, [
            h(2, "一、辯論的基本概念"),
            p("辯論是雙方針對同一個辯題，各自建立立場並以論據說服評審的活動。正方需要證明辯題成立，反方則要指出正方論證的不足或提出替代方案。"),
            h(3, "立場與舉證責任"),
            bullet("正方負有主要舉證責任，必須說明現況有什麼問題、為什麼需要改變。"),
            bullet("反方不一定要提出新方案，只要讓評審相信正方的理由不夠充分即可。"),
            h(2, "二、論點的結構"),
            p("老師介紹了「主張、理由、證據」三段式結構：先清楚說出主張，再給出支持的理由，最後用數據、案例或權威說法佐證。"),
            numbered("主張：一句話說完你要證明什麼。"),
            numbered("理由：為什麼這個主張成立，最好不超過三點。"),
            numbered("證據：具體、可查證的資料，並說明它和理由的關係。"),
            quote("沒有證據的理由只是意見；沒有理由的證據只是資料。"),
            h(2, "三、反駁技巧"),
            p("反駁時先複述對方論點，確認理解正確，再從三個方向攻擊：證據是否可靠、推論是否跳躍、結論是否過度延伸。"),
            toggle("課堂練習：手機是否應該帶進教室", [
                p("正方：手機可以查資料、拍下板書，禁止反而降低學習效率。"),
                p("反方：手機容易分心，研究顯示課堂使用社群媒體與成績呈負相關。"),
            ]),
            h(2, "四、作業"),
            todo("下週三前寫好一篇 300 字的立論稿", checked: false),
            todo("找兩篇和辯題相關的新聞當證據", checked: false),
            divider(),
            p("下次上課會分組模擬一場完整的辯論賽，每組 4 人。"),
        ], context: context)

        setContent(bio, [
            h(2, "胺基酸的結構"),
            p("每個胺基酸都有一個中心碳原子，連接胺基（–NH₂）、羧基（–COOH）、氫原子和一個側鏈（R 基）。不同的 R 基決定了胺基酸的性質。"),
            bullet("非極性：例如甘胺酸、丙胺酸"),
            bullet("極性不帶電：例如絲胺酸"),
            bullet("帶電：例如離胺酸（帶正電）、天門冬胺酸（帶負電）"),
            h(2, "肽鍵與蛋白質"),
            p("兩個胺基酸的羧基與胺基脫水縮合形成肽鍵。許多胺基酸連成多肽鏈，再摺疊成具有功能的蛋白質。"),
            table([["結構層次", "說明"], ["一級", "胺基酸的排列順序"], ["二級", "α 螺旋、β 摺板（氫鍵）"], ["三級", "整條鏈的立體摺疊"], ["四級", "多條多肽鏈組合"]]),
            callout("📝", "期末考範圍：胺基酸分類、肽鍵形成、蛋白質四級結構。"),
        ], context: context)

        setContent(visits, [
            h(2, "參訪行程"),
            p("上午參觀實驗室與系館，下午聽系主任介紹課程與畢業出路。"),
            h(3, "觀察與心得"),
            bullet("大一以基礎科學為主，大二開始分組。"),
            bullet("實驗課比例高，需要寫完整的實驗報告。"),
            bookmark("https://www.example.com/admission", "招生資訊"),
            todo("整理照片並寫參訪心得", checked: true),
        ], context: context)

        setContent(projects, [
            p("自己做的小工具與點子。"),
            code("let greeting = \"Hello, Folio\"\nprint(greeting)", language: "swift"),
            unsupported("form"),
            p("上面是 App 還不支援的區塊：內容原樣保留，可以到 Notion 編輯。"),
        ], context: context)

        setContent(school, [p("學校相關的頁面都放在這裡。"), childPage(notes), childDatabase(todos)], context: context)
        setContent(notes, [p("每堂課一頁。"), childPage(debate), childPage(bio)], context: context)

        try? context.save()
    }

    // MARK: - 建資料

    private static func rowProperties(title: String, status: String, due: String) -> JSONValue {
        let titleValue: [String: JSONValue] = ["id": .string("title"), "type": .string("title"), "title": .array([textItem(title)])]
        let statusBody: [String: JSONValue] = ["name": .string(status), "color": .string(statusColor(status))]
        let statusValue: [String: JSONValue] = ["id": .string("s"), "type": .string("status"), "status": .object(statusBody)]
        let dateBody: [String: JSONValue] = ["start": .string(due), "end": .null]
        let dateValue: [String: JSONValue] = ["id": .string("d"), "type": .string("date"), "date": .object(dateBody)]
        let selectBody: [String: JSONValue] = ["name": .string(subject(for: title)), "color": .string("purple")]
        let selectValue: [String: JSONValue] = ["id": .string("c"), "type": .string("select"), "select": .object(selectBody)]
        let properties: [String: JSONValue] = [
            "名稱": .object(titleValue),
            "狀態": .object(statusValue),
            "截止日": .object(dateValue),
            "科目": .object(selectValue),
        ]
        return .object(properties)
    }

    /// 「學校待辦」資料來源的欄位（編輯屬性、新增項目時用）
    private static func sampleSchema() -> JSONValue {
        func options(_ list: [(String, String)]) -> JSONValue {
            .object(["options": .array(list.map { JSONValue.object(["name": .string($0.0), "color": .string($0.1)]) })])
        }
        func property(_ id: String, _ name: String, _ type: String, _ body: JSONValue) -> JSONValue {
            .object(["id": .string(id), "name": .string(name), "type": .string(type), type: body])
        }
        let schema: [String: JSONValue] = [
            "名稱": property("title", "名稱", "title", .object([:])),
            "狀態": property("s", "狀態", "status", options([("未開始", "default"), ("進行中", "blue"), ("完成", "green")])),
            "截止日": property("d", "截止日", "date", .object([:])),
            "科目": property("c", "科目", "select", options([("英文", "purple"), ("化學", "purple"), ("生物", "purple"), ("社團", "purple")])),
        ]
        return .object(schema)
    }

    private static func statusColor(_ status: String) -> String {
        switch status {
        case "完成": "green"
        case "進行中": "blue"
        default: "default"
        }
    }

    private static func subject(for title: String) -> String {
        for subject in ["英文", "化學", "生物"] where title.contains(subject) { return subject }
        return "社團"
    }

    private static func sampleID(_ key: String) -> String {
        // 固定格式的假 ID，不會和真的 Notion ID 撞
        let hex = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return NotionID.normalize("f0110" + hex.prefix(27))
    }

    private static func page(_ key: String, _ title: String, _ icon: String?, parent: PageRecord?, edited: Date,
                             kind: PageKind = .page, parentKind: ParentKind? = nil) -> PageRecord {
        let record = PageRecord(notionID: sampleID(key), kind: kind, title: title, parentID: parent?.notionID,
                                parentKind: parentKind ?? (parent == nil ? .workspace : .page), lastEditedTime: edited)
        record.iconEmoji = icon
        record.isSample = true
        record.createdTime = edited.addingTimeInterval(-86_400 * 3)
        return record
    }

    private struct SampleBlock {
        var json: JSONValue
        var children: [SampleBlock] = []
    }

    private static var counter = 0

    private static func block(_ type: String, _ body: [String: JSONValue], children: [SampleBlock] = []) -> SampleBlock {
        counter += 1
        let id = sampleID("blk\(counter)\(type)")
        let json = JSONValue.object([
            "object": .string("block"),
            "id": .string(id),
            "type": .string(type),
            "has_children": .bool(!children.isEmpty),
            type: .object(body),
        ])
        return SampleBlock(json: json, children: children)
    }

    private static func textItem(_ text: String, bold: Bool = false) -> JSONValue {
        .object([
            "type": .string("text"),
            "plain_text": .string(text),
            "text": .object(["content": .string(text)]),
            "annotations": .object(["bold": .bool(bold), "italic": .bool(false), "strikethrough": .bool(false),
                                    "underline": .bool(false), "code": .bool(false), "color": .string("default")]),
        ])
    }

    private static func rich(_ text: String) -> JSONValue { .array([textItem(text)]) }

    private static func p(_ t: String) -> SampleBlock { block("paragraph", ["rich_text": rich(t)]) }
    private static func h(_ level: Int, _ t: String) -> SampleBlock { block("heading_\(level)", ["rich_text": rich(t), "is_toggleable": .bool(false)]) }
    private static func bullet(_ t: String) -> SampleBlock { block("bulleted_list_item", ["rich_text": rich(t)]) }
    private static func numbered(_ t: String) -> SampleBlock { block("numbered_list_item", ["rich_text": rich(t)]) }
    private static func quote(_ t: String) -> SampleBlock { block("quote", ["rich_text": rich(t)]) }
    private static func todo(_ t: String, checked: Bool) -> SampleBlock { block("to_do", ["rich_text": rich(t), "checked": .bool(checked)]) }
    private static func divider() -> SampleBlock { block("divider", [:]) }
    private static func toggle(_ t: String, _ children: [SampleBlock]) -> SampleBlock { block("toggle", ["rich_text": rich(t)], children: children) }
    private static func callout(_ icon: String, _ t: String) -> SampleBlock {
        block("callout", ["rich_text": rich(t), "icon": .object(["type": .string("emoji"), "emoji": .string(icon)]), "color": .string("gray_background")])
    }
    private static func code(_ t: String, language: String) -> SampleBlock { block("code", ["rich_text": rich(t), "language": .string(language), "caption": .array([])]) }
    private static func bookmark(_ url: String, _ caption: String) -> SampleBlock { block("bookmark", ["url": .string(url), "caption": rich(caption)]) }
    private static func unsupported(_ type: String) -> SampleBlock {
        counter += 1
        return SampleBlock(json: .object(["object": .string("block"), "id": .string(sampleID("uns\(counter)")), "type": .string("unsupported"),
                                          "block_type": .string(type), "has_children": .bool(false), "unsupported": .object([:])]))
    }
    private static func childPage(_ page: PageRecord) -> SampleBlock {
        SampleBlock(json: .object(["object": .string("block"), "id": .string(page.notionID), "type": .string("child_page"),
                                   "has_children": .bool(true), "child_page": .object(["title": .string(page.title)])]))
    }
    private static func childDatabase(_ page: PageRecord) -> SampleBlock {
        SampleBlock(json: .object(["object": .string("block"), "id": .string(page.notionID), "type": .string("child_database"),
                                   "has_children": .bool(false), "child_database": .object(["title": .string(page.title)])]))
    }
    private static func table(_ rows: [[String]]) -> SampleBlock {
        let children = rows.map { cells in block("table_row", ["cells": .array(cells.map { rich($0) })]) }
        return block("table", ["table_width": .number(Double(rows.first?.count ?? 0)), "has_column_header": .bool(true), "has_row_header": .bool(false)], children: children)
    }

    private static func setContent(_ page: PageRecord, _ blocks: [SampleBlock], context: ModelContext) {
        var rows: [BlockRecord] = []
        func add(_ list: [SampleBlock], parent: String?, depth: Int) {
            for (index, b) in list.enumerated() {
                let id = b.json["id"]?.string ?? UUID().uuidString
                let type = b.json["type"]?.string ?? "paragraph"
                rows.append(BlockRecord(blockID: id, pageID: page.notionID, parentBlockID: parent, order: index, depth: depth,
                                        type: type, hasChildren: !b.children.isEmpty, raw: b.json.encoded(), lastEditedTime: page.lastEditedTime))
                // 子頁面、子資料庫的內容屬於自己，不放在這頁
                if !NoteBlock.childrenBelongElsewhere(type) { add(b.children, parent: id, depth: depth + 1) }
            }
        }
        add(blocks, parent: nil, depth: 0)
        for row in rows { context.insert(row) }
        let tree = BlockTree.build(rows.map { BlockTree.Row(blockID: $0.blockID, parentBlockID: $0.parentBlockID, order: $0.order, raw: $0.raw) })
        let text = PlainText.render(tree)
        page.plainText = text
        page.contentHash = PlainText.hash(text)
        page.contentEditedTime = page.lastEditedTime
        page.contentFetchedAt = .now
    }
}
