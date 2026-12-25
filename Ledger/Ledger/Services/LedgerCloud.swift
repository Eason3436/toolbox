import CryptoKit
import Foundation
import Security
import SwiftData
import UIKit

// 把交易同步到使用者自己的 Supabase，讓 AI（Claude 的 Supabase 連接器）讀取、分析。
// 只上傳分析需要的欄位，而且先去識別：
// - 不傳精確時間：日期只到「日／週／月」，時段（早上／下午／晚上／深夜）預設不傳
// - 不傳位置、分店、地址、原始通知文字、卡號、餘額、建立時間
// - 交易 ID 不是 App 裡的 UUID，是用私人 Token 做的 HMAC（換 Token 就對不起來）
// - 商家、帳戶名稱、備註、發票品項各自可以關掉
// 資料表與 RPC 在 Ledger/supabase/schema.sql；App 只能透過 RPC 寫入，用 publishable key 讀不到任何資料。

// MARK: - 上傳哪些資料

enum CloudDatePrecision: String, CaseIterable, Identifiable, Codable {
    case day, week, month
    var id: String { rawValue }
    var label: String {
        switch self {
        case .day: "日"
        case .week: "週"
        case .month: "月"
        }
    }
}

enum CloudRange: String, CaseIterable, Identifiable, Codable {
    case months3, year1, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .months3: "最近 3 個月"
        case .year1: "最近 1 年"
        case .all: "全部"
        }
    }

    /// 這個日期（含）之後的交易才上傳；nil = 全部
    func cutoff(now: Date = .now, calendar: Calendar = .current) -> Date? {
        let start = calendar.startOfDay(for: now)
        switch self {
        case .months3: return calendar.date(byAdding: .month, value: -3, to: start)
        case .year1: return calendar.date(byAdding: .year, value: -1, to: start)
        case .all: return nil
        }
    }
}

struct CloudPrivacy: Codable, Equatable {
    var precision: CloudDatePrecision = .day
    var daypart = false
    var merchant = true
    var accountName = false
    var note = false
    var items = false
    var range: CloudRange = .all

    private static let key = "cloudPrivacy"

    static func load() -> CloudPrivacy {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode(CloudPrivacy.self, from: data) else { return CloudPrivacy() }
        return value
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

// MARK: - 一筆交易 → 一列

/// 從 Entry 抄出來的值（純資料，方便測試）
struct CloudEntrySnapshot {
    var id: UUID
    var kind: EntryKind
    var amount: Double
    var currency: String
    var date: Date
    var title: String
    var category: String?
    var subcategory: String?
    var accountKind: AccountKind?
    var accountName: String?
    var toAccountName: String?
    var payMethod: String?
    var recurring: Bool
    var excludeFromBudget: Bool
    var note: String
    var items: [Receipt.Item]
}

extension CloudEntrySnapshot {
    @MainActor
    init(_ e: Entry) {
        let cat = e.category
        self.init(
            id: e.id,
            kind: e.kind,
            amount: e.amount,
            currency: e.account?.currency ?? Prefs.mainCurrency,
            date: e.date,
            title: e.title,
            category: cat?.main.name,
            subcategory: cat?.isSub == true ? cat?.name : nil,
            accountKind: e.account?.kind,
            accountName: e.account?.name,
            toAccountName: e.toAccount?.name,
            payMethod: e.payMethod,
            recurring: e.bill != nil,
            excludeFromBudget: e.excludeFromBudget,
            note: e.note,
            items: Receipt.from(e.receiptJSON)?.items ?? []
        )
    }
}

enum CloudRow {
    /// 雲端用的交易 ID：HMAC(Token, UUID) 前 16 bytes。同一支手機同一筆交易永遠一樣，但從雲端推不回 App 的 UUID
    static func id(for uuid: UUID, key: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(uuid.uuidString.utf8), using: SymmetricKey(data: Data(key.utf8)))
        return Data(mac).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func daypart(hour: Int) -> String {
        switch hour {
        case 5..<11: "早上"
        case 11..<17: "下午"
        case 17..<22: "晚上"
        default: "深夜"
        }
    }

    /// 機器讀的日期字串（不是給人看的，所以固定格式）
    static func ymd(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func ym(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    /// 那一週的星期一
    static func weekStart(_ date: Date, calendar: Calendar) -> Date {
        var cal = calendar
        cal.firstWeekday = 2
        cal.minimumDaysInFirstWeek = 4
        return cal.dateInterval(of: .weekOfYear, for: date)?.start ?? cal.startOfDay(for: date)
    }

    static func make(_ s: CloudEntrySnapshot, privacy p: CloudPrivacy, key: String, calendar: Calendar = .current) -> [String: Any] {
        func text(_ value: String?, _ on: Bool) -> Any {
            guard on, let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return NSNull() }
            return v
        }
        let week: Any = p.precision == .month ? NSNull() : ymd(weekStart(s.date, calendar: calendar), calendar: calendar)
        let day: Any = p.precision == .day ? ymd(s.date, calendar: calendar) : NSNull()
        let part: Any = p.daypart ? daypart(hour: calendar.component(.hour, from: s.date)) : NSNull()
        let items: Any = p.items && !s.items.isEmpty
            ? s.items.map { ["name": $0.name, "quantity": $0.quantity, "price": $0.price] as [String: Any] }
            : NSNull()
        return [
            "id": id(for: s.id, key: key),
            "kind": s.kind.rawValue,
            "amount": (s.amount * 100).rounded() / 100,
            "currency": s.currency.uppercased(),
            "month": ym(s.date, calendar: calendar),
            "week": week,
            "day": day,
            "daypart": part,
            "category": text(s.category, true),
            "subcategory": text(s.subcategory, true),
            "merchant": text(s.title, p.merchant),
            "account_type": s.accountKind.map { $0.label as Any } ?? NSNull(),
            "account": text(s.accountName, p.accountName),
            "to_account": text(s.toAccountName, p.accountName && s.kind == .transfer),
            "pay_method": text(s.payMethod, p.accountName),
            "recurring": s.recurring,
            "exclude_from_budget": s.excludeFromBudget,
            "note": text(s.note, p.note),
            "items": items,
        ]
    }

    static func hash(_ row: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 比對上次上傳的內容：要新增／更新的列、要從雲端刪掉的 ID
    static func diff(rows: [[String: Any]], uploaded: [String: String]) -> (upserts: [[String: Any]], hashes: [String: String], removed: [String]) {
        var upserts: [[String: Any]] = []
        var hashes: [String: String] = [:]
        for row in rows {
            guard let id = row["id"] as? String else { continue }
            let h = hash(row)
            hashes[id] = h
            if uploaded[id] != h { upserts.append(row) }
        }
        let removed = uploaded.keys.filter { hashes[$0] == nil }.sorted()
        return (upserts, hashes, removed)
    }
}

// MARK: - 同步

enum CloudSyncError: LocalizedError {
    case notConfigured
    case invalidKey
    case unauthorized
    case notBound(CloudBinding)
    case missingFunction
    case keychain
    case badURL
    case server(Int, String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: "還沒連上 Supabase。"
        case .invalidKey: "Supabase 不接受這組 key，請檢查 publishable key。"
        case .unauthorized: "Supabase 不接受這支手機的登記，請中斷連線後重新登記。"
        case .notBound(.unregistered): "這支手機還沒登記。把登記碼交給管理員，登記好再按一次「連線」。"
        case .notBound(.otherPhone): "這個專案登記的是另一支手機，要換成這支得由管理員更換登記。"
        case .notBound: "這支手機還沒登記，或專案登記的是另一支手機。請把登記碼交給管理員確認。"
        case .missingFunction: "專案裡找不到記帳用的函式，請先在專案執行 schema.sql。"
        case .keychain: "鑰匙圈暫時不能用，請解鎖 iPhone 後再試一次。"
        case .badURL: "網址要是 https:// 開頭的 Supabase 專案網址。"
        case .server(let code, let message): "Supabase 錯誤 \(code)：\(message)"
        }
    }
}

@MainActor
enum LedgerCloud {
    private static let defaults = UserDefaults.standard
    private static let lastSyncKey = "cloudLastSync"
    private static let lastResultKey = "cloudLastResult"
    private static var running = false

    static var isConnected: Bool { CloudKeychain.get(.token) != nil && CloudKeychain.get(.url) != nil }
    static var projectHost: String? { CloudKeychain.get(.url).flatMap { URL(string: $0)?.host() } }
    static var lastSync: Date? { defaults.object(forKey: lastSyncKey) as? Date }
    static var lastResult: String? { defaults.string(forKey: lastResultKey) }

    // MARK: 連線

    /// 給管理員登記用的登記碼（Token 的雜湊，不是 Token）
    static func deviceCode() throws -> String {
        CloudBinding.deviceCode(token: try deviceToken())
    }

    /// 上次填過、還沒連上的網址和 key（等管理員登記時不用重填）
    static var draft: (url: String, apiKey: String) {
        (CloudKeychain.get(.draftURL) ?? "", CloudKeychain.get(.draftAPIKey) ?? "")
    }

    /// 確認這支手機已經由管理員登記；沒登記就丟出 notBound，Token 留著，登記後再連一次即可
    static func connect(url: String, apiKey: String) async throws {
        let root = try normalized(url)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw CloudSyncError.notConfigured }
        let token = try deviceToken()
        CloudKeychain.set(root, for: .draftURL)
        CloudKeychain.set(key, for: .draftAPIKey)
        let claim = try await rpc("ledger_claim", ["token": token], root: root, apiKey: key)
        guard CloudBinding.isAccepted(claim) else {
            throw CloudSyncError.notBound(try await bindingStatus(token: token, root: root, apiKey: key))
        }
        CloudKeychain.set(root, for: .url)
        CloudKeychain.set(key, for: .apiKey)
        CloudKeychain.delete(.draftURL)
        CloudKeychain.delete(.draftAPIKey)
        CloudState.uploaded = [:]
    }

    private static func bindingStatus(token: String, root: String, apiKey: String) async throws -> CloudBinding {
        do {
            return CloudBinding(status: try await rpc("ledger_binding_status", ["token": token], root: root, apiKey: apiKey))
        } catch CloudSyncError.missingFunction {
            // 後端還沒加這個函式：照實說分不出來
            return CloudBinding(status: nil)
        }
    }

    /// 刪掉雲端所有交易、解除綁定，再忘掉這台的設定。
    /// 回傳 false：雲端已經不接受這支手機，只在手機上中斷，雲端資料沒有刪
    static func disconnect() async throws -> Bool {
        var cloudDeleted = true
        if let token = CloudKeychain.get(.token), isConnected {
            do {
                _ = try await rpc("ledger_disconnect", ["token": token])
            } catch CloudSyncError.unauthorized {
                cloudDeleted = false
            }
        }
        forget()
        return cloudDeleted
    }

    /// 只在手機上忘掉連線（雲端資料不動）。Token 留著，登記碼才不會變
    private static func forget() {
        CloudKeychain.delete(.url)
        CloudKeychain.delete(.apiKey)
        CloudState.uploaded = [:]
        defaults.removeObject(forKey: lastSyncKey)
        defaults.removeObject(forKey: lastResultKey)
    }

    /// 這支手機固定的 Token：第一次用到時產生並存好，之後都是同一個。
    /// 讀取失敗不能當成「沒有」，否則會蓋掉已經登記的 Token
    private static func deviceToken() throws -> String {
        if let token = try CloudKeychain.read(.token) { return token }
        let token = try randomToken()
        CloudKeychain.set(token, for: .token)
        guard try CloudKeychain.read(.token) == token else { throw CloudSyncError.keychain }
        return token
    }

    // MARK: 上傳

    /// 打開 App 時呼叫；force 為 false 時 5 分鐘內不重複
    @discardableResult
    static func run(force: Bool = false) async -> String? {
        guard isConnected, let token = CloudKeychain.get(.token) else { return nil }
        if !force, let last = lastSync, Date.now.timeIntervalSince(last) < 300 { return nil }
        guard !running else { return nil }
        running = true
        defer { running = false }
        do {
            let rows = currentRows(token: token)
            let plan = CloudRow.diff(rows: rows, uploaded: CloudState.uploaded)
            var removed = plan.removed
            var sent = 0
            var start = 0
            // 一次最多 500 筆；刪除跟第一批一起送
            repeat {
                let batch = Array(plan.upserts[start..<min(plan.upserts.count, start + 500)])
                if batch.isEmpty && removed.isEmpty { break }
                _ = try await rpc("ledger_push", ["token": token, "entries": batch, "removed": removed])
                var done = CloudState.uploaded
                for id in removed { done[id] = nil }
                for row in batch { if let id = row["id"] as? String { done[id] = plan.hashes[id] } }
                CloudState.uploaded = done
                sent += batch.count
                removed = []
                start += 500
            } while start < plan.upserts.count
            let msg: String
            if sent == 0 && plan.removed.isEmpty {
                msg = "已是最新（共 \(rows.count) 筆）"
            } else {
                var parts: [String] = []
                if sent > 0 { parts.append("上傳 \(sent) 筆") }
                if !plan.removed.isEmpty { parts.append("刪除 \(plan.removed.count) 筆") }
                msg = "已同步：" + parts.joined(separator: "、")
            }
            defaults.set(Date.now, forKey: lastSyncKey)
            defaults.set(msg, forKey: lastResultKey)
            return msg
        } catch {
            let msg = "同步失敗：\(error.localizedDescription)"
            defaults.set(msg, forKey: lastResultKey)
            return msg
        }
    }

    /// 清空雲端再全部重傳（換了手機資料或對不上時用）
    static func reupload() async -> String {
        guard let token = CloudKeychain.get(.token) else { return CloudSyncError.notConfigured.localizedDescription }
        do {
            _ = try await rpc("ledger_reset", ["token": token])
            CloudState.uploaded = [:]
        } catch {
            return "清空失敗：\(error.localizedDescription)"
        }
        return await run(force: true) ?? ""
    }

    /// 離開 App 時把剛記的帳送上去（向系統要一點背景時間）
    static func runInBackground() {
        guard isConnected else { return }
        var task: UIBackgroundTaskIdentifier = .invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "LedgerCloud") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        Task {
            await run(force: true)
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
    }

    /// 目前設定下會送出的所有列
    static func currentRows(token: String, privacy: CloudPrivacy = .load()) -> [[String: Any]] {
        var descriptor = FetchDescriptor<Entry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        if let cutoff = privacy.range.cutoff() {
            descriptor.predicate = #Predicate<Entry> { $0.date >= cutoff }
        }
        let entries = (try? Store.context.fetch(descriptor)) ?? []
        return entries.map { CloudRow.make(CloudEntrySnapshot($0), privacy: privacy, key: token) }
    }

    /// 設定頁的預覽：最近一筆會變成什麼樣子
    static func previewRow(privacy: CloudPrivacy) -> [String: Any]? {
        var descriptor = FetchDescriptor<Entry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1
        guard let e = try? Store.context.fetch(descriptor).first else { return nil }
        return CloudRow.make(CloudEntrySnapshot(e), privacy: privacy, key: CloudKeychain.get(.token) ?? "preview")
    }

    // MARK: HTTP（Supabase RPC）

    private static func normalized(_ url: String) throws -> String {
        var root = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while root.hasSuffix("/") { root.removeLast() }
        if root.hasSuffix("/rest/v1") { root = String(root.dropLast(8)) }
        guard let u = URL(string: root), u.scheme == "https", u.host() != nil else { throw CloudSyncError.badURL }
        return root
    }

    private static func randomToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw CloudSyncError.keychain }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func rpc(_ name: String, _ body: [String: Any], root: String? = nil, apiKey: String? = nil) async throws -> Data {
        guard let root = root ?? CloudKeychain.get(.url), let key = apiKey ?? CloudKeychain.get(.apiKey),
              let endpoint = URL(string: root + "/rest/v1/rpc/" + name) else { throw CloudSyncError.notConfigured }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue(key, forHTTPHeaderField: "apikey")
        // 新版 publishable key（sb_publishable_…）不是 JWT，不能放 Authorization
        if !key.hasPrefix("sb_") { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return data
        case 401: throw CloudSyncError.invalidKey
        case 403: throw CloudSyncError.unauthorized // ledger_* 的 errcode 28000
        case 404: throw CloudSyncError.missingFunction
        default: throw CloudSyncError.server(status, String(data: data.prefix(300), encoding: .utf8) ?? "")
        }
    }
}

// MARK: - 已上傳的內容（id → 雜湊），內容變了才重傳

@MainActor
enum CloudState {
    private static var fileURL: URL {
        let dir = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("LedgerCloudState.json")
    }

    private static var cache: [String: String]?

    static var uploaded: [String: String] {
        get {
            if let cache { return cache }
            let value = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            cache = value
            return value
        }
        set {
            cache = newValue
            if let data = try? JSONEncoder().encode(newValue) { try? data.write(to: fileURL, options: .atomic) }
        }
    }
}

// MARK: - 鑰匙圈（網址、key、Token 都不放 UserDefaults）

enum CloudKeychain {
    enum Item: String { case url, apiKey, token, draftURL, draftAPIKey }

    private static let service = "com.eason3436.ledger.supabase"

    private static func query(_ item: Item) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: item.rawValue]
    }

    static func get(_ item: Item) -> String? { try? read(item) }

    /// nil = 沒有這一項；讀不到（例如手機還沒解鎖）會丟錯，不會混在一起
    static func read(_ item: Item) throws -> String? {
        var q = query(item)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = out as? Data else { throw CloudSyncError.keychain }
        let s = String(data: data, encoding: .utf8)
        return s?.isEmpty == false ? s : nil
    }

    static func set(_ value: String, for item: Item) {
        delete(item)
        var q = query(item)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(_ item: Item) {
        SecItemDelete(query(item) as CFDictionary)
    }
}
