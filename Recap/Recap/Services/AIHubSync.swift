import Foundation
import Observation
import Security

/// 把課堂（中繼資料、校正版逐字稿、課堂筆記與重點）同步到 AI Hub，讓其他 AI 也讀得到。
///
/// - 用使用者在「設定 → AI Hub 同步」輸入的 Supabase 專案網址和鑰匙圈裡的私人 Token（X-Recap-Token），網址、Token 都不在程式裡
///   （1.9.0 以前這組設定在「Muse 同步」，存的位置沒變，升級後不用重新輸入）
/// - 只送課堂，不送日常錄音、音檔、原始辨識（欄位規則在 `AIHubPayload`）
/// - 內容沒變不重送；同一堂課重送只會更新（後端用課堂 id upsert）
/// - 只讀本機資料、狀態另外存在 UserDefaults，失敗或離線不影響閱讀和播放
@MainActor
@Observable
final class AIHubSync {
    static let shared = AIHubSync()

    struct Record: Codable, Hashable {
        /// 上次成功送出的內容雜湊
        var hash: String?
        var syncedAt: Date?
        var error: String?
        /// 這份內容被後端拒絕（格式、太大）：自動同步不再重送，內容變了或手動按才再試
        var rejectedHash: String?
    }

    enum LectureState: Equatable {
        /// 還沒下課、還在轉文字或沒有內容
        case notReady
        case pending
        case synced(Date)
        case failed(String)
    }

    struct Overview: Equatable {
        var ready = 0
        var synced = 0
        var failed = 0
        var pending: Int { ready - synced }
    }

    private(set) var records: [String: Record] = [:]
    /// 同步中：已完成幾堂／共幾堂
    private(set) var progress: (done: Int, total: Int)?
    private(set) var lastRun: Date?
    private(set) var lastMessage: String?
    /// 課堂 id → 錄音 ID（音檔過了保留天數會被刪掉，ID 先記下來）
    @ObservationIgnored private var recordingIDs: [String: [String]] = [:]
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let session = AIHubSync.makeSession()

    private nonisolated static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 180
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    private nonisolated static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff,
    ]

    var isRunning: Bool { progress != nil }

    private enum Key {
        static let records = "aihubSync.records"
        static let recordingIDs = "aihubSync.recordingIDs"
        static let lastRun = "aihubSync.lastRun"
        static let lastMessage = "aihubSync.lastMessage"
        static let project = "aihubSync.project"
    }

    private init() {
        if let data = defaults.data(forKey: Key.records), let saved = try? JSONDecoder().decode([String: Record].self, from: data) {
            records = saved
        }
        recordingIDs = defaults.dictionary(forKey: Key.recordingIDs) as? [String: [String]] ?? [:]
        lastRun = defaults.object(forKey: Key.lastRun) as? Date
        lastMessage = defaults.string(forKey: Key.lastMessage)
    }

    // MARK: - 狀態

    private var settings: AppSettings { .shared }
    private var store: RecapStore { .shared }

    var isConnected: Bool { settings.canAIHubSync }

    func state(for lecture: Lecture) -> LectureState {
        guard let item = prepared(lecture, day: DayKey.key(for: lecture.start)) else { return .notReady }
        let record = records[item.id]
        if record?.hash == item.hash, let date = record?.syncedAt { return .synced(date) }
        if let error = record?.error { return .failed(error) }
        return .pending
    }

    func overview() -> Overview {
        var result = Overview()
        for (lecture, day) in allLectures() {
            guard let item = prepared(lecture, day: day) else { continue }
            result.ready += 1
            let record = records[item.id]
            if record?.hash == item.hash, record?.syncedAt != nil {
                result.synced += 1
            } else if record?.error != nil {
                result.failed += 1
            }
        }
        return result
    }

    // MARK: - 觸發

    /// 轉錄、校正、筆記整理完之後呼叫：設定有開才同步，只送還沒同步或內容變了的課
    func autoSync() async {
        rememberRecordingIDs()
        guard settings.aihubAutoSync, isConnected else { return }
        await sync(only: nil, automatic: true)
    }

    /// 刪音檔之前先把錄音 ID 記下來（之後補傳舊課還有 ID）
    func rememberRecordingIDs() {
        var changed = false
        for lecture in store.allLectures {
            let ids = currentRecordingIDs(lecture)
            guard !ids.isEmpty else { continue }
            let key = lecture.id.uuidString
            var known = recordingIDs[key] ?? []
            for id in ids where !known.contains(id) {
                known.append(id)
                changed = true
            }
            recordingIDs[key] = known
        }
        if changed { defaults.set(recordingIDs, forKey: Key.recordingIDs) }
    }

    // MARK: - 同步

    /// - Parameters:
    ///   - only: 只同步這幾堂（手動「同步這堂課」：內容沒變也重送）；nil＝全部還沒同步或內容變了的
    ///   - automatic: 自動同步不重送被後端拒絕過的同一份內容
    @discardableResult
    func sync(only: Set<UUID>? = nil, automatic: Bool = false) async -> String {
        guard isConnected, let endpoint = AIHubPayload.endpoint(projectURL: settings.syncServerURL) else {
            return finish("還沒連上 Supabase 專案，請先到設定 → AI Hub 同步連線。", record: false)
        }
        guard !isRunning else { return "同步中…" }
        resetIfProjectChanged()
        rememberRecordingIDs()

        var items: [Prepared] = []
        var tooLarge = 0
        for (lecture, day) in allLectures() {
            if let only, !only.contains(lecture.id) { continue }
            guard let item = prepared(lecture, day: day) else { continue }
            let record = records[item.id]
            if only == nil, record?.hash == item.hash, record?.syncedAt != nil { continue }
            if automatic, record?.rejectedHash == item.hash { continue }
            if let problem = AIHubPayload.problem(item.payload, encodedBytes: item.json.count) {
                mark(item.id, failure: problem, rejectedHash: item.hash)
                tooLarge += 1
                continue
            }
            items.append(item)
        }
        guard !items.isEmpty else {
            let message: String
            if tooLarge > 0 {
                message = "有 \(tooLarge.formatted()) 堂課超過 AI Hub 的大小上限，沒有送出。"
            } else if only != nil {
                message = "這堂課還不能同步（還沒下課或還沒有內容）。"
            } else {
                message = "沒有要同步的課堂。"
            }
            return finish(message, record: !automatic || tooLarge > 0)
        }

        progress = (0, items.count)
        defer { progress = nil }
        var sent = 0
        var failed = 0
        let ranges = AIHubPayload.batches(sizes: items.map(\.json.count))
        for range in ranges {
            let batch = Array(items[range])
            do {
                try await send(batch, to: endpoint)
                sent += batch.count
            } catch SendError.unauthorized {
                for item in batch { mark(item.id, failure: SendError.unauthorized.message) }
                return finish("同步失敗：\(SendError.unauthorized.message)", sent: sent)
            } catch SendError.rejected(let code, let message) where batch.count > 1 {
                // 一批是同一個交易：有一堂不合格整批都不會寫入，改成一堂一堂送找出是哪一堂
                appLog.error("AI Hub 批次被拒（\(code)）：\(message)，改成逐堂送")
                for item in batch {
                    do {
                        try await send([item], to: endpoint)
                        sent += 1
                    } catch let error as SendError {
                        failed += 1
                        mark(item.id, failure: error.message, rejectedHash: error.isRejection ? item.hash : nil)
                        if !error.isRejection { return finish("同步中斷：\(error.message)", sent: sent) }
                    } catch {
                        failed += 1
                        mark(item.id, failure: error.localizedDescription)
                    }
                    progress = (min(items.count, sent + failed), items.count)
                }
                continue
            } catch let error as SendError {
                failed += batch.count
                for item in batch { mark(item.id, failure: error.message, rejectedHash: error.isRejection ? item.hash : nil) }
                // 沒網路、伺服器忙：後面的也不用試了，下次再補
                if !error.isRejection { return finish("同步中斷：\(error.message)。下次整理完或按「補傳」會再試。", sent: sent) }
            } catch {
                failed += batch.count
                for item in batch { mark(item.id, failure: error.localizedDescription) }
                return finish("同步中斷：\(error.localizedDescription)", sent: sent)
            }
            progress = (min(items.count, sent + failed), items.count)
        }
        if failed > 0 { return finish("已同步 \(sent.formatted()) 堂，\(failed.formatted()) 堂失敗。", sent: sent) }
        return finish("已同步 \(sent.formatted()) 堂課到 AI Hub。", sent: sent)
    }

    /// 設定頁「測試連線」：GET /status
    func testConnection() async -> (ok: Bool, message: String) {
        guard isConnected, let url = AIHubPayload.endpoint(projectURL: settings.syncServerURL, path: "/status") else {
            return (false, "還沒連上 Supabase 專案。")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(settings.syncToken, forHTTPHeaderField: "X-Recap-Token")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch status {
            case 200..<300: return (true, AIHubPayload.statusSummary(data))
            case 401: return (false, SendError.unauthorized.message)
            case 404: return (false, "找不到 AI Hub 同步服務（recap-sync 還沒部署在這個專案）。")
            default: return (false, "伺服器回應 \(status)：\(AIHubPayload.errorMessage(data) ?? "沒有說明")")
            }
        } catch {
            return (false, "連不上：\(error.localizedDescription)")
        }
    }

    // MARK: - 連線（第一次綁定）

    enum ConnectError: LocalizedError {
        case invalidURL
        case claimedByOther
        case unauthorized
        case server(Int, String)

        var errorDescription: String? {
            switch self {
            case .invalidURL: "專案網址要是 https 開頭（例如 https://xxxx.supabase.co）。"
            case .claimedByOther: "這個 Supabase 專案已經綁定別的裝置（Token 不同），不能再綁這支手機。"
            case .unauthorized: "Supabase 拒絕了這個 publishable key，請確認有沒有貼錯。"
            case .server(let code, let message): "Supabase 錯誤 \(code)：\(message)"
            }
        }
    }

    /// 向專案「認領」：第一次連線時 App 自己產生私人 Token（只存鑰匙圈），之後專案只接受這支手機的 Token。
    /// 已經有 Token 就沿用（重新連線不會換 Token）。
    func connect(url: String, apiKey: String) async throws {
        var root = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while root.hasSuffix("/") { root.removeLast() }
        if root.hasSuffix("/rest/v1") { root = String(root.dropLast(8)) }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let endpoint = URL(string: root + "/rest/v1/rpc/recap_claim"), endpoint.scheme == "https", endpoint.host != nil else {
            throw ConnectError.invalidURL
        }
        let token = settings.syncToken.isEmpty ? Self.randomToken() : settings.syncToken
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue(key, forHTTPHeaderField: "apikey")
        // 新版 publishable key（sb_publishable_…）不是 JWT，不能放 Authorization
        if !key.hasPrefix("sb_") { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.setValue(token, forHTTPHeaderField: "x-recap-token")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["token": token])
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: break
        case 401, 403: throw ConnectError.unauthorized
        default: throw ConnectError.server(status, String(data: data.prefix(300), encoding: .utf8) ?? "")
        }
        guard String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == "true" else {
            throw ConnectError.claimedByOther
        }
        settings.syncServerURL = root
        settings.syncAPIKey = key
        settings.syncToken = token
    }

    private nonisolated static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 內部

    private struct Prepared {
        var id: String
        var payload: AIHubLecturePayload
        var json: Data
        var hash: String
    }

    private enum SendError: Error {
        case unauthorized
        /// 400、409、413、415：內容本身不被接受，重送也一樣
        case rejected(Int, String)
        /// 沒網路、逾時、5xx、429：可以之後再試
        case transient(String)

        var isRejection: Bool { if case .rejected = self { true } else { false } }

        var message: String {
            switch self {
            case .unauthorized: "AI Hub 不認得這支手機的 Token，請到設定 → AI Hub 同步重新連線。"
            case .rejected(409, _): "AI Hub 上同一個 ID 是日常錄音，不會覆寫。"
            case .rejected(413, _): "資料太大，AI Hub 不收。"
            case .rejected(let code, let message): "AI Hub 不接受這堂課（\(code)）：\(message)"
            case .transient(let message): message
            }
        }
    }

    private func allLectures() -> [(Lecture, String)] {
        store.dayKeys.flatMap { key in store.day(key).lectures.map { ($0, key) } }
    }

    private func currentRecordingIDs(_ lecture: Lecture) -> [String] {
        lecture.orderedParts.map(\.file) + lecture.lines.compactMap(\.part)
    }

    private func source(_ lecture: Lecture, day: String) -> AIHubLectureSource {
        let summary = lecture.summary.map {
            AIHubLectureSource.Summary(title: $0.title, overview: $0.overview, keyPoints: $0.keyPoints, terms: $0.terms,
                                       todos: $0.todos, examPoints: $0.examPoints ?? [], generatedAt: $0.generatedAt)
        }
        let subject = lecture.subject.flatMap { $0 == .general ? nil : $0.title }
        return AIHubLectureSource(
            id: lecture.id,
            day: day,
            title: lecture.displayTitle,
            subject: subject,
            start: lecture.start,
            end: lecture.end,
            waitingForTranscription: lecture.needsTranscription,
            recordingIDs: currentRecordingIDs(lecture) + (recordingIDs[lecture.id.uuidString] ?? []),
            lines: lecture.lines.map { AIHubLectureSource.Line(source: $0.source, corrected: $0.corrected) },
            correctionIsCurrent: lecture.correctionIsCurrent,
            correctionRevision: lecture.correction?.revision,
            correctionRules: lecture.correction?.rules,
            correctedAt: lecture.correction?.correctedAt,
            mergedTranscript: lecture.refinedTranscript,
            notesHTML: lecture.richNotes,
            summary: summary
        )
    }

    private func prepared(_ lecture: Lecture, day: String) -> Prepared? {
        guard let payload = AIHubPayload.make(source(lecture, day: day)),
              let json = try? AIHubPayload.encode(payload) else { return nil }
        return Prepared(id: payload.id, payload: payload, json: json, hash: AIHubPayload.fingerprint(json))
    }

    private func send(_ batch: [Prepared], to endpoint: URL) async throws {
        let body = batch.count == 1 ? batch[0].json : AIHubPayload.batchBody(batch.map(\.json))
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(settings.syncToken, forHTTPHeaderField: "X-Recap-Token")

        var attempt = 0
        while true {
            attempt += 1
            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                switch status {
                case 200..<300:
                    let accepted = Set(AIHubPayload.acceptedIDs(data) ?? [])
                    let now = Date.now
                    for item in batch where accepted.isEmpty || accepted.contains(item.id) {
                        records[item.id] = Record(hash: item.hash, syncedAt: now, error: nil, rejectedHash: nil)
                    }
                    saveRecords()
                    return
                case 401:
                    throw SendError.unauthorized
                case 400, 403, 405, 409, 413, 415, 422:
                    throw SendError.rejected(status, AIHubPayload.errorMessage(data) ?? "沒有說明")
                default:
                    // 5xx、429：同一份內容重送是安全的（後端 upsert），稍等再試兩次
                    let message = "伺服器暫時有問題（\(status)）"
                    guard attempt < 3 else { throw SendError.transient(message) }
                }
            } catch let error as SendError {
                throw error
            } catch let error as URLError where Self.offlineCodes.contains(error.code) {
                throw SendError.transient("目前沒有網路")
            } catch {
                guard attempt < 3 else { throw SendError.transient("連不上 AI Hub：\(error.localizedDescription)") }
            }
            try? await Task.sleep(for: .seconds(attempt == 1 ? 2 : 6))
        }
    }

    private func mark(_ id: String, failure: String, rejectedHash: String? = nil) {
        var record = records[id] ?? Record()
        record.error = failure
        if let rejectedHash { record.rejectedHash = rejectedHash }
        records[id] = record
        saveRecords()
    }

    private func saveRecords() {
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: Key.records) }
    }

    /// 換了 Supabase 專案：之前的同步紀錄不算數
    private func resetIfProjectChanged() {
        let project = AIHubPayload.endpoint(projectURL: settings.syncServerURL)?.host ?? ""
        let saved = defaults.string(forKey: Key.project)
        guard saved != project else { return }
        if saved != nil {
            records = [:]
            saveRecords()
        }
        defaults.set(project, forKey: Key.project)
    }

    @discardableResult
    private func finish(_ message: String, sent: Int = 0, record: Bool = true) -> String {
        if record {
            lastMessage = message
            defaults.set(message, forKey: Key.lastMessage)
            if sent > 0 {
                lastRun = .now
                defaults.set(lastRun, forKey: Key.lastRun)
            }
        }
        appLog.info("AI Hub 同步：\(message)")
        return message
    }
}
