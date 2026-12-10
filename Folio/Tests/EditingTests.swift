import Foundation
import Testing
@testable import Folio

private func json(_ text: String) -> JSONValue {
    JSONValue.decode(Data(text.utf8))!
}

private var taipei: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
    return calendar
}

private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
    taipei.date(from: DateComponents(year: y, month: m, day: d))!
}

struct RichTextEditingTests {
    private var styled: RichText {
        var bold = RichSpan(text: "粗體")
        bold.bold = true
        var link = RichSpan(text: "連結")
        link.href = "https://example.com"
        return RichText(spans: [bold, RichSpan(text: "普通"), link])
    }

    @Test func keepsUntouchedSpans() {
        let edited = RichTextEditing.apply(styled, newText: "粗體普通字連結")
        #expect(edited.plain == "粗體普通字連結")
        #expect(edited.spans.first?.bold == true)
        #expect(edited.spans.last?.href == "https://example.com")
    }

    @Test func insertedTextDoesNotInheritLink() {
        let edited = RichTextEditing.apply(styled, newText: "粗體普通連結！")
        let last = edited.spans.last
        #expect(last?.text.hasSuffix("！") == true)
        #expect(last?.href == nil || last?.text == "連結")
        #expect(edited.plain == "粗體普通連結！")
    }

    @Test func unchangedTextReturnsSameRichText() {
        #expect(RichTextEditing.apply(styled, newText: styled.plain) == styled)
    }

    @Test func splitAndConcatRoundTrip() {
        let (a, b) = RichTextEditing.split(styled, at: 3)
        #expect(a.plain == "粗體普")
        #expect(b.plain == "通連結")
        #expect(RichTextEditing.concat(a, b).plain == styled.plain)
    }

    @Test func longTextIsChunked() {
        let text = String(repeating: "字", count: 4000)
        let items = RichTextEditing.items(RichText(spans: [RichSpan(text: text)]))
        #expect(items.count == 3)
        for item in items {
            #expect((item["text"]?["content"]?.string?.utf16.count ?? 0) <= RichTextEditing.maxItemLength)
        }
        #expect(items.compactMap { $0["text"]?["content"]?.string }.joined() == text)
    }

    @Test func unsafeLinksAreDropped() {
        var span = RichSpan(text: "x")
        span.href = "javascript:alert(1)"
        let item = RichTextEditing.items(RichText(spans: [span])).first
        #expect(item?["text"]?["link"]?.isNull == true)
    }

    @Test func pageMentionIsWrittenBack() {
        let rich = RichText(json("""
        [{"type":"mention","plain_text":"專題","href":"https://www.notion.so/abc","mention":{"type":"page","page":{"id":"1f2e3d4c-5b6a-7988-1726-354453627180"}},"annotations":{"bold":false,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}}]
        """))
        let item = RichTextEditing.items(rich).first
        #expect(item?["type"]?.string == "mention")
        #expect(item?["mention"]?["page"]?["id"]?.string == "1f2e3d4c-5b6a-7988-1726-354453627180")
    }
}

struct BlockWriteTests {
    private let todo = json("""
    {"object":"block","id":"b1","type":"to_do","to_do":{"rich_text":[{"type":"text","plain_text":"交報告","text":{"content":"交報告","link":null},"annotations":{"bold":false,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}}],"checked":false,"color":"red"}}
    """)

    @Test func fingerprintIncludesChecked() {
        #expect(BlockWrite.fingerprint(todo) == "to_do|交報告|o")
        let checked = BlockWrite.localRaw(updating: todo, rich: BlockWrite.richText(todo), checked: true)
        #expect(BlockWrite.fingerprint(checked) == "to_do|交報告|x")
    }

    @Test func localRawKeepsOtherFields() {
        let updated = BlockWrite.localRaw(updating: todo, rich: RichText(spans: [RichSpan(text: "交期末報告")]), checked: false)
        #expect(updated["to_do"]?["color"]?.string == "red")
        #expect(updated["id"]?.string == "b1")
        #expect(BlockWrite.richText(updated).plain == "交期末報告")
    }

    @Test func updatePayloadOnlySendsTextAndChecked() {
        let payload = BlockWrite.updatePayload(type: "to_do", rich: RichText(spans: [RichSpan(text: "a")]), checked: true)
        let body = payload["to_do"]?.object ?? [:]
        #expect(Set(body.keys) == ["rich_text", "checked"])
    }

    @Test func unknownTypesAreNotEditable() {
        #expect(!BlockWrite.isEditable("synced_block"))
        #expect(!BlockWrite.isEditable("table"))
        #expect(BlockWrite.isEditable("callout"))
    }
}

struct PropertyCodecTests {
    @Test func parsesSchemaWithTitleFirst() {
        let schema = SchemaProperty.parse(json("""
        {"狀態":{"id":"s","name":"狀態","type":"status","status":{"options":[{"name":"未開始","color":"gray"},{"name":"完成","color":"green"}]}},
         "名稱":{"id":"title","name":"名稱","type":"title","title":{}}}
        """).object ?? [:])
        #expect(schema.first?.type == "title")
        #expect(schema.last?.options.map(\.name) == ["未開始", "完成"])
        #expect(schema.last?.color(of: "完成") == "green")
    }

    @Test func writesChoiceAndCheckbox() {
        let status = PropertyCodec.write(type: "status", draft: .choice("完成"), original: nil)
        #expect(status?["status"]?["name"]?.string == "完成")
        let box = PropertyCodec.write(type: "checkbox", draft: .checkbox(true), original: nil)
        #expect(box?["checkbox"]?.bool == true)
    }

    @Test func rejectsInvalidNumbers() {
        #expect(PropertyCodec.write(type: "number", draft: .number("abc"), original: nil) == nil)
        #expect(PropertyCodec.write(type: "number", draft: .number("1,200"), original: nil)?["number"]?.double == 1200)
    }

    @Test func dateOnlyStringHasNoTime() {
        let text = PropertyCodec.dateString(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 9))!, hasTime: false)
        #expect(text == "2026-12-09")
    }

    @Test func dropsDateRangeEndBeforeStart() {
        let original = json(#"{"type":"date","date":{"start":"2026-12-01","end":"2026-12-05"}}"#)
        let late = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 10))!
        let written = PropertyCodec.write(type: "date", draft: .date(late, hasTime: false), original: original)
        #expect(written?["date"]?["end"] == nil)
        let early = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 2))!
        let kept = PropertyCodec.write(type: "date", draft: .date(early, hasTime: false), original: original)
        #expect(kept?["date"]?["end"]?.string == "2026-12-05")
    }
}

struct QueryInterpreterTests {
    private let now = day(2026, 12, 9).addingTimeInterval(10 * 3600)

    @Test func splitsTimeAndTerms() {
        let intent = QueryInterpreter.interpret("上週寫的辯論筆記", now: now, calendar: taipei)
        #expect(intent.terms == "辯論")
        #expect(intent.rangeLabel == "上週")
        #expect(intent.range?.start == day(2026, 11, 30))
        #expect(intent.range?.end == day(2026, 12, 7))
    }

    @Test func lastNDays() {
        let intent = QueryInterpreter.interpret("最近3天的期末考", now: now, calendar: taipei)
        #expect(intent.terms == "期末考")
        #expect(intent.range?.start == day(2026, 12, 6))
    }

    @Test func chineseNumberOfDays() {
        let intent = QueryInterpreter.interpret("最近三天的期末考", now: now, calendar: taipei)
        #expect(intent.terms == "期末考")
        #expect(intent.range?.start == day(2026, 12, 6))
        #expect(QueryInterpreter.number("十二") == 12)
    }

    @Test func timeOnly() {
        let intent = QueryInterpreter.interpret("上週寫的筆記", now: now, calendar: taipei)
        #expect(intent.terms.isEmpty)
        #expect(intent.hasFilters)
    }

    @Test func plainQueryIsUntouched() {
        let intent = QueryInterpreter.interpret("反駁技巧", now: now, calendar: taipei)
        #expect(intent.terms == "反駁技巧")
        #expect(!intent.hasFilters)
    }

    @Test func fillerOnlyFallsBackToQuery() {
        let intent = QueryInterpreter.interpret("筆記", now: now, calendar: taipei)
        #expect(intent.terms == "筆記")
    }
}
