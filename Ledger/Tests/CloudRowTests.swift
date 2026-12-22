import XCTest
@testable import Ledger

/// 同步到 Supabase 前的去識別：不能有精確時間、位置，關掉的欄位要是 null
final class CloudRowTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Taipei")!
        return c
    }()

    /// 2026-12-10（星期四）21:37:12 台灣時間
    private var date: Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 21, minute: 37, second: 12))!
    }

    private func snapshot(kind: EntryKind = .expense) -> CloudEntrySnapshot {
        CloudEntrySnapshot(
            id: UUID(uuidString: "8E4F7A0C-1B2D-4C3E-9F10-112233445566")!,
            kind: kind, amount: 85.004, currency: "twd", date: date,
            title: " 全家 ", category: "餐飲", subcategory: "飲料",
            accountKind: .credit, accountName: "國泰 CUBE", toAccountName: "現金",
            payMethod: "Apple Pay", recurring: false, excludeFromBudget: false,
            note: "跟同學", items: [Receipt.Item(name: "拿鐵", quantity: 1, price: 85)]
        )
    }

    private let key = String(repeating: "ab", count: 32)

    func testDefaultsHideTimeAndPersonalFields() {
        let row = CloudRow.make(snapshot(), privacy: CloudPrivacy(), key: key, calendar: cal)
        XCTAssertEqual(row["day"] as? String, "2026-12-10")
        XCTAssertEqual(row["week"] as? String, "2026-12-07")
        XCTAssertEqual(row["month"] as? String, "2026-12")
        XCTAssertTrue(row["daypart"] is NSNull)
        XCTAssertEqual(row["merchant"] as? String, "全家")
        XCTAssertTrue(row["account"] is NSNull)
        XCTAssertTrue(row["pay_method"] is NSNull)
        XCTAssertTrue(row["note"] is NSNull)
        XCTAssertTrue(row["items"] is NSNull)
        XCTAssertEqual(row["account_type"] as? String, "信用卡")
        XCTAssertEqual(row["currency"] as? String, "TWD")
        XCTAssertEqual(row["amount"] as? Double, 85)
        // 不能有任何精確時間或位置
        let json = String(data: try! JSONSerialization.data(withJSONObject: row), encoding: .utf8)!
        XCTAssertFalse(json.contains("21:37"))
        XCTAssertFalse(json.contains("T21"))
        for banned in ["date", "created_at", "latitude", "longitude", "branch", "raw"] {
            XCTAssertNil(row[banned], banned)
        }
    }

    func testCoarserPrecision() {
        var p = CloudPrivacy()
        p.precision = .week
        var row = CloudRow.make(snapshot(), privacy: p, key: key, calendar: cal)
        XCTAssertTrue(row["day"] is NSNull)
        XCTAssertEqual(row["week"] as? String, "2026-12-07")
        p.precision = .month
        row = CloudRow.make(snapshot(), privacy: p, key: key, calendar: cal)
        XCTAssertTrue(row["day"] is NSNull)
        XCTAssertTrue(row["week"] is NSNull)
        XCTAssertEqual(row["month"] as? String, "2026-12")
    }

    func testOptionalFieldsWhenOn() {
        var p = CloudPrivacy()
        p.daypart = true
        p.accountName = true
        p.note = true
        p.items = true
        p.merchant = false
        let row = CloudRow.make(snapshot(), privacy: p, key: key, calendar: cal)
        XCTAssertEqual(row["daypart"] as? String, "晚上")
        XCTAssertEqual(row["account"] as? String, "國泰 CUBE")
        XCTAssertTrue(row["to_account"] is NSNull) // 不是轉帳
        XCTAssertEqual(row["pay_method"] as? String, "Apple Pay")
        XCTAssertEqual(row["note"] as? String, "跟同學")
        XCTAssertEqual((row["items"] as? [[String: Any]])?.first?["name"] as? String, "拿鐵")
        XCTAssertTrue(row["merchant"] is NSNull)
        let transfer = CloudRow.make(snapshot(kind: .transfer), privacy: p, key: key, calendar: cal)
        XCTAssertEqual(transfer["to_account"] as? String, "現金")
    }

    func testDayparts() {
        XCTAssertEqual(CloudRow.daypart(hour: 4), "深夜")
        XCTAssertEqual(CloudRow.daypart(hour: 5), "早上")
        XCTAssertEqual(CloudRow.daypart(hour: 11), "下午")
        XCTAssertEqual(CloudRow.daypart(hour: 17), "晚上")
        XCTAssertEqual(CloudRow.daypart(hour: 22), "深夜")
    }

    func testIDIsStablePseudonym() {
        let uuid = snapshot().id
        let a = CloudRow.id(for: uuid, key: key)
        XCTAssertEqual(a, CloudRow.id(for: uuid, key: key))
        XCTAssertEqual(a.count, 32)
        XCTAssertNotEqual(a, CloudRow.id(for: uuid, key: String(repeating: "cd", count: 32)))
        XCTAssertFalse(a.uppercased().contains("8E4F7A0C"))
    }

    func testDiff() {
        let row = CloudRow.make(snapshot(), privacy: CloudPrivacy(), key: key, calendar: cal)
        let id = row["id"] as! String
        let first = CloudRow.diff(rows: [row], uploaded: ["gone": "x"])
        XCTAssertEqual(first.upserts.count, 1)
        XCTAssertEqual(first.removed, ["gone"])
        let second = CloudRow.diff(rows: [row], uploaded: first.hashes)
        XCTAssertTrue(second.upserts.isEmpty)
        XCTAssertTrue(second.removed.isEmpty)
        // 改了設定（例如打開時段）→ 要重傳
        var p = CloudPrivacy()
        p.daypart = true
        let changed = CloudRow.make(snapshot(), privacy: p, key: key, calendar: cal)
        XCTAssertEqual(CloudRow.diff(rows: [changed], uploaded: first.hashes).upserts.count, 1)
        XCTAssertEqual(changed["id"] as? String, id)
    }
}
