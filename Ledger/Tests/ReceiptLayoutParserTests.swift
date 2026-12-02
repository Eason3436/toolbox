import XCTest
@testable import Ledger

final class ReceiptLayoutParserTests: XCTestCase {
    typealias P = ReceiptLayoutParser

    /// 用截圖上的像素位置（左上原點）做出 Vision 的文字框
    private func obs(_ text: String, x: Double, top: Double, width: Double? = nil,
                     height: Double = 34, imageWidth: Double = 921, imageHeight: Double = 2000) -> P.Observation {
        let w = width ?? Double(text.count) * 28
        return P.Observation(text: text,
                             minX: x / imageWidth,
                             minY: 1 - (top + height) / imageHeight,
                             width: w / imageWidth,
                             height: height / imageHeight)
    }

    /// 雲端發票 App 的發票明細截圖（萊爾富）
    private var cloudInvoice: [P.Observation] {
        [
            obs("9:54", x: 110, top: 50),
            obs("返回", x: 92, top: 162),
            obs("發票明細", x: 390, top: 162),
            obs("未開獎", x: 392, top: 295),
            obs("115年11-12月", x: 248, top: 375, height: 60),
            obs("GT26604846", x: 233, top: 485, height: 60),
            obs("2026/11/30 14:06:00", x: 290, top: 578),
            obs("雲端發票", x: 245, top: 637),
            obs("手機條碼：/T4Y4552", x: 388, top: 637),
            obs("萊爾富國際股份有限公司第五五三一營業處", x: 50, top: 732),
            obs("地址：彰化縣彰化市林森路200號", x: 50, top: 788),
            obs("Ⅲ", x: 535, top: 788),
            obs("營業人統編：60928056", x: 50, top: 846),
            obs("捐贈發票", x: 124, top: 970),
            obs("品名", x: 50, top: 1143),
            obs("數量", x: 620, top: 1143),
            obs("小計", x: 808, top: 1143),
            obs("藏-生乳布丁", x: 50, top: 1198),
            obs("x1", x: 650, top: 1198),
            obs("45", x: 828, top: 1198),
            obs("樂天小熊餅巧克", x: 50, top: 1257),
            obs("x1", x: 650, top: 1257),
            obs("45", x: 828, top: 1257),
            obs("促銷折扣", x: 50, top: 1316),
            obs("x1", x: 650, top: 1316),
            obs("-4", x: 828, top: 1316),
            obs("共 3 項", x: 50, top: 1398),
            obs("合計 86", x: 743, top: 1398),
        ]
    }

    func testCloudInvoiceScreenshot() {
        let r = P.parse(P.lines(from: cloudInvoice))
        XCTAssertTrue(r.foundHeader)
        XCTAssertEqual(r.items, [
            .init(name: "藏-生乳布丁", quantity: 1, price: 45),
            .init(name: "樂天小熊餅巧克", quantity: 1, price: 45),
            .init(name: "促銷折扣", quantity: 1, price: -4),
        ])
        XCTAssertEqual(r.total, 86)
        XCTAssertEqual(r.itemCount, 3)
        XCTAssertTrue(r.itemsAreReliable)
        XCTAssertEqual(r.invoiceNumber, "GT26604846")
        XCTAssertEqual(r.date, "2026/11/30 14:06:00")
        XCTAssertEqual(r.address, "彰化縣彰化市林森路200號")
        XCTAssertEqual(r.company, "萊爾富國際股份有限公司第五五三一營業處")
        XCTAssertEqual(P.shortStoreName(r.company!), "萊爾富")
    }

    /// Vision 把整列認成一個框、x1 認成 xl、負號認成長破折號
    func testMergedBoxesAndOCRMistakes() {
        let o: [P.Observation] = [
            obs("品名 數量 小計", x: 50, top: 1143, width: 800),
            obs("藏-生乳布丁   xl   45", x: 50, top: 1198, width: 810),
            obs("樂天小熊餅巧克", x: 50, top: 1257),
            obs("×1 45", x: 650, top: 1257, width: 210),
            obs("促銷折扣", x: 50, top: 1316),
            obs("x 1", x: 650, top: 1316, width: 50),
            obs("–4", x: 828, top: 1316),
            obs("共3項", x: 50, top: 1398),
            obs("合計86", x: 743, top: 1398),
        ]
        let r = P.parse(P.lines(from: o))
        XCTAssertEqual(r.items.map(\.name), ["藏-生乳布丁", "樂天小熊餅巧克", "促銷折扣"])
        XCTAssertEqual(r.items.map(\.quantity), [1, 1, 1])
        XCTAssertEqual(r.items.map(\.price), [45, 45, -4])
        XCTAssertEqual(r.total, 86)
        XCTAssertTrue(r.itemsAreReliable)
    }

    /// 數量大於 1：小計不能被當成數量
    func testQuantityAboveOne() {
        let o: [P.Observation] = [
            obs("品名", x: 50, top: 100), obs("數量", x: 620, top: 100), obs("小計", x: 808, top: 100),
            obs("御飯糰鮪魚", x: 50, top: 160), obs("x2", x: 650, top: 160), obs("70", x: 828, top: 160),
            obs("可樂 600ml", x: 50, top: 220), obs("x1", x: 650, top: 220), obs("29", x: 828, top: 220),
            obs("共 2 項", x: 50, top: 300), obs("合計 99", x: 743, top: 300),
        ]
        let r = P.parse(P.lines(from: o))
        XCTAssertEqual(r.items, [
            .init(name: "御飯糰鮪魚", quantity: 2, price: 70),
            .init(name: "可樂 600ml", quantity: 1, price: 29),
        ])
        XCTAssertTrue(r.itemsAreReliable)
    }

    /// 表頭沒有 x 記號，數量欄只有數字
    func testPlainQuantityColumn() {
        let o: [P.Observation] = [
            obs("品名", x: 50, top: 100), obs("數量", x: 620, top: 100), obs("金額", x: 808, top: 100),
            obs("拿鐵", x: 50, top: 160), obs("2", x: 650, top: 160), obs("130", x: 828, top: 160),
            obs("總計：130", x: 700, top: 240),
        ]
        let r = P.parse(P.lines(from: o))
        XCTAssertEqual(r.items, [.init(name: "拿鐵", quantity: 2, price: 130)])
        XCTAssertEqual(r.total, 130)
    }

    /// 品名、數量、單價、金額四欄
    func testFourColumns() {
        let o: [P.Observation] = [
            obs("品名", x: 50, top: 100), obs("數量", x: 450, top: 100), obs("單價", x: 620, top: 100), obs("金額", x: 808, top: 100),
            obs("鮮奶茶", x: 50, top: 160), obs("3", x: 470, top: 160), obs("35", x: 630, top: 160), obs("105", x: 820, top: 160),
            obs("合計 105", x: 700, top: 240),
        ]
        let r = P.parse(P.lines(from: o))
        XCTAssertEqual(r.items, [.init(name: "鮮奶茶", quantity: 3, price: 105)])
        XCTAssertTrue(r.itemsAreReliable)
    }

    /// 紙本證明聯：沒有表頭、「單價x數量 金額TX」
    func testPaperReceiptWithoutHeader() {
        let o: [P.Observation] = [
            obs("統一超商股份有限公司", x: 50, top: 60),
            obs("2026-11-30 08:12:45", x: 50, top: 120),
            obs("賣方 12345678", x: 50, top: 180),
            obs("鮮奶茶", x: 50, top: 260), obs("35x2", x: 500, top: 260), obs("70TX", x: 780, top: 260),
            obs("茶葉蛋", x: 50, top: 320), obs("13x1", x: 500, top: 320), obs("13TX", x: 780, top: 320),
            obs("總計：83", x: 50, top: 400),
        ]
        let r = P.parse(P.lines(from: o))
        XCTAssertFalse(r.foundHeader)
        XCTAssertEqual(r.items, [
            .init(name: "鮮奶茶", quantity: 2, price: 70),
            .init(name: "茶葉蛋", quantity: 1, price: 13),
        ])
        XCTAssertEqual(r.total, 83)
        XCTAssertTrue(r.itemsAreReliable)
        XCTAssertEqual(r.date, "2026/11/30 08:12:45")
        XCTAssertNil(r.invoiceNumber)
        XCTAssertEqual(P.shortStoreName(r.company!), "統一超商")
    }

    /// 品名太長換行
    func testWrappedName() {
        let o: [P.Observation] = [
            obs("品名", x: 50, top: 100), obs("數量", x: 620, top: 100), obs("小計", x: 808, top: 100),
            obs("光泉高品質鮮乳全脂", x: 50, top: 160), obs("x1", x: 650, top: 160), obs("95", x: 828, top: 160),
            obs("936ml", x: 50, top: 200),
            obs("共 1 項", x: 50, top: 300), obs("合計 95", x: 743, top: 300),
        ]
        let r = P.parse(P.lines(from: o))
        XCTAssertEqual(r.items, [.init(name: "光泉高品質鮮乳全脂936ml", quantity: 1, price: 95)])
    }

    /// 品項加起來跟合計對不上、也沒有項數：不可信，交給 AI
    func testUnreliableWhenSumMismatches() {
        let o: [P.Observation] = [
            obs("品名", x: 50, top: 100), obs("數量", x: 620, top: 100), obs("小計", x: 808, top: 100),
            obs("拿鐵", x: 50, top: 160), obs("x1", x: 650, top: 160), obs("65", x: 828, top: 160),
            obs("合計 130", x: 743, top: 240),
        ]
        XCTAssertFalse(P.parse(P.lines(from: o)).itemsAreReliable)
    }

    func testNumbers() {
        XCTAssertEqual(P.number("45"), 45)
        XCTAssertEqual(P.number("-4"), -4)
        XCTAssertEqual(P.number("–4"), -4)
        XCTAssertEqual(P.number("1,280"), 1280)
        XCTAssertEqual(P.number("$45"), 45)
        XCTAssertEqual(P.number("70TX"), 70)
        XCTAssertNil(P.number("x1"))
        XCTAssertNil(P.number("60928056123"))
        XCTAssertEqual(P.quantityMark("x1"), 1)
        XCTAssertEqual(P.quantityMark("xl"), 1)
        XCTAssertEqual(P.quantityMark("×3"), 3)
        XCTAssertNil(P.quantityMark("45"))
    }

    func testDates() {
        XCTAssertEqual(P.date(in: "115年11-12月\n2026/11/30 14:06:00"), "2026/11/30 14:06:00")
        XCTAssertEqual(P.date(in: "115/11/30 9:05"), "2026/11/30 09:05")
        XCTAssertNil(P.date(in: "115年11-12月"))
    }
}
