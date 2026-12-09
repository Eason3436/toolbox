import Foundation
import Testing
@testable import Folio

private func json(_ text: String) -> JSONValue {
    JSONValue.decode(Data(text.utf8))!
}

struct NotionIDTests {
    @Test func normalizesDashlessIDs() {
        #expect(NotionID.normalize("1F2E3D4C5B6A79881726354453627180") == "1f2e3d4c-5b6a-7988-1726-354453627180")
    }

    @Test func extractsIDFromURL() {
        let url = "https://www.notion.so/workspace/Debate-notes-1f2e3d4c5b6a79881726354453627180?pvs=4"
        #expect(NotionID.fromURLOrID(url) == "1f2e3d4c-5b6a-7988-1726-354453627180")
    }

    @Test func rewritesNotionLinksToAppLinks() {
        let url = URL(string: "https://www.notion.so/Page-1f2e3d4c5b6a79881726354453627180")!
        #expect(AppLink.pageID(from: AppLink.rewrite(url)) == "1f2e3d4c-5b6a-7988-1726-354453627180")
        let other = URL(string: "https://example.com/a")!
        #expect(AppLink.rewrite(other) == other)
    }
}

struct RichTextTests {
    @Test func parsesAnnotationsAndLinks() {
        let rich = RichText(json("""
        [{"type":"text","plain_text":"粗體","text":{"content":"粗體","link":null},"annotations":{"bold":true,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"red"}},
         {"type":"text","plain_text":" 連結","href":"https://example.com","text":{"content":" 連結","link":{"url":"https://example.com"}},"annotations":{"bold":false,"italic":true,"strikethrough":false,"underline":false,"code":false,"color":"default"}},
         {"type":"mention","plain_text":"另一頁","mention":{"type":"page","page":{"id":"1f2e3d4c5b6a79881726354453627180"}},"annotations":{"bold":false,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}}]
        """))
        #expect(rich.plain == "粗體 連結另一頁")
        #expect(rich.spans[0].bold)
        #expect(rich.spans[0].color == "red")
        #expect(rich.spans[1].italic)
        #expect(rich.spans[1].href == "https://example.com")
        #expect(rich.spans[2].mentionedPageID == "1f2e3d4c-5b6a-7988-1726-354453627180")
        let attributed = rich.attributed()
        #expect(String(attributed.characters) == "粗體 連結另一頁")
    }
}

struct BlockParsingTests {
    @Test func parsesCommonBlocks() {
        let todo = NoteBlock(json: json("""
        {"object":"block","id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","type":"to_do","has_children":false,
         "to_do":{"rich_text":[{"type":"text","plain_text":"交作業","text":{"content":"交作業"}}],"checked":true,"color":"default"}}
        """))
        #expect(todo.content == .todo(RichText(spans: [RichSpan(text: "交作業")]), checked: true))

        let heading = NoteBlock(json: json("""
        {"id":"b","type":"heading_2","heading_2":{"rich_text":[],"is_toggleable":true}}
        """))
        if case .heading(let level, _, let toggleable) = heading.content {
            #expect(level == 2)
            #expect(toggleable)
        } else {
            Issue.record("heading 沒解析出來")
        }
    }

    @Test func unknownBlocksAreKeptAsUnsupported() {
        let block = NoteBlock(json: json("""
        {"id":"c","type":"unsupported","block_type":"form","unsupported":{}}
        """))
        #expect(block.content == .unsupported(type: "form"))
        let future = NoteBlock(json: json("""
        {"id":"d","type":"hologram","hologram":{"x":1}}
        """))
        #expect(future.content == .unsupported(type: "hologram"))
    }

    @Test func rawJSONRoundTripsWithoutLosingFields() {
        let original = json("""
        {"id":"e","type":"paragraph","paragraph":{"rich_text":[],"color":"blue","future_field":{"n":1,"list":[true,null,2.5]}}}
        """)
        let roundTripped = JSONValue.decode(original.encoded())
        #expect(roundTripped == original)
    }

    @Test func treeAndPlainTextKeepStructure() {
        func row(_ id: String, parent: String?, order: Int, _ body: String) -> BlockTree.Row {
            BlockTree.Row(blockID: id, parentBlockID: parent, order: order, raw: Data(body.utf8))
        }
        let rows = [
            row("2", parent: nil, order: 1, #"{"id":"2","type":"numbered_list_item","numbered_list_item":{"rich_text":[{"plain_text":"第二"}]}}"#),
            row("1", parent: nil, order: 0, #"{"id":"1","type":"numbered_list_item","numbered_list_item":{"rich_text":[{"plain_text":"第一"}]}}"#),
            row("3", parent: "1", order: 0, #"{"id":"3","type":"bulleted_list_item","bulleted_list_item":{"rich_text":[{"plain_text":"子項目"}]}}"#),
        ]
        let tree = BlockTree.build(rows)
        #expect(tree.count == 2)
        #expect(tree[0].children.count == 1)
        #expect(PlainText.render(tree) == "1. 第一\n  - 子項目\n2. 第二")
    }

    @Test func hashChangesWithContent() {
        #expect(PlainText.hash("a") != PlainText.hash("b"))
        #expect(PlainText.hash("a") == PlainText.hash("a"))
    }
}

struct NotionItemTests {
    @Test func parsesPageTitleAndParent() {
        let item = NotionItem(json("""
        {"object":"page","id":"1f2e3d4c5b6a79881726354453627180","created_time":"2026-12-01T10:00:00.000Z","last_edited_time":"2026-12-09T08:30:00.000Z",
         "in_trash":false,"parent":{"type":"page_id","page_id":"2f2e3d4c5b6a79881726354453627180"},
         "icon":{"type":"emoji","emoji":"📒"},
         "properties":{"title":{"id":"title","type":"title","title":[{"plain_text":"上課筆記"}]}}}
        """))
        #expect(item?.title == "上課筆記")
        #expect(item?.iconEmoji == "📒")
        #expect(item?.parentKind == .page)
        #expect(item?.parentID == "2f2e3d4c-5b6a-7988-1726-354453627180")
        #expect(item?.kind == .page)
    }

    @Test func dataSourceUsesDatabaseParent() {
        let item = NotionItem(json("""
        {"object":"data_source","id":"3f2e3d4c5b6a79881726354453627180","title":[{"plain_text":"學校待辦"}],"last_edited_time":"2026-12-09T08:30:00.000Z",
         "parent":{"type":"database_id","database_id":"4f2e3d4c5b6a79881726354453627180"},
         "database_parent":{"type":"page_id","page_id":"5f2e3d4c5b6a79881726354453627180"}}
        """))
        #expect(item?.kind == .dataSource)
        #expect(item?.title == "學校待辦")
        #expect(item?.databaseID == "4f2e3d4c-5b6a-7988-1726-354453627180")
        #expect(item?.parentID == "5f2e3d4c-5b6a-7988-1726-354453627180")
        #expect(item?.parentKind == .page)
    }

    @Test func parsesDisplayableProperties() {
        let properties = json("""
        {"狀態":{"type":"status","status":{"name":"進行中","color":"blue"}},
         "截止日":{"type":"date","date":{"start":"2026-12-10","end":null}},
         "完成":{"type":"checkbox","checkbox":false},
         "關聯":{"type":"relation","relation":[]}}
        """).object!
        let values = PropertyValue.parse(properties)
        #expect(values.count == 3)
        #expect(values.first?.name == "狀態")
    }

    @Test func dateOnlyStringsUseLocalDay() {
        let date = NotionDate.parse("2026-12-10")!
        let day = Calendar.current.component(.day, from: date)
        #expect(day == 10)
    }
}
