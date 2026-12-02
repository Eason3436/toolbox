import Foundation

/// 助理的請求走背景 URLSession：送出後關掉螢幕、App 被系統暫停，請求還是由系統繼續傳完，
/// 回到 App 時回覆已經在了（一回來就收到），不會因為關螢幕就失敗。
///
/// - 背景 session 只能上傳檔案，所以 body 先寫成暫存檔
/// - 不讓系統在背景叫醒 App（sessionSendsLaunchEvents = false）：在 LiveContainer 裡被叫醒的會是 LiveContainer 本身，
///   回覆等回到 App 時才交給我們；App 只是被暫停（不是被關掉）時，等著的 continuation 都還在
/// - 這台裝置不能用背景 session 時，改用一般的 URLSession（跟以前一樣，關螢幕會斷）
final class AssistantTransport: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = AssistantTransport()
    static let identifier = "com.eason3436.enrecall.assistant"

    private final class Pending {
        var data = Data()
        let file: URL
        let continuation: CheckedContinuation<(Data, URLResponse), Error>

        init(file: URL, continuation: CheckedContinuation<(Data, URLResponse), Error>) {
            self.file = file
            self.continuation = continuation
        }
    }

    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]
    private var backgroundUnavailable = false
    private var session: URLSession!

    private override init() {
        super.init()
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = false
        // 代理等完整回覆才回傳，中間沒有資料：等待時間跟以前一樣
        configuration.timeoutIntervalForRequest = AssistantConfig.requestTimeout
        configuration.timeoutIntervalForResource = 30 * 60
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let body = request.httpBody, !lock.withLock({ backgroundUnavailable }) else {
            return try await URLSession.shared.data(for: request)
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "assistant-\(UUID().uuidString).json")
        try body.write(to: file, options: .atomic)
        var upload = request
        upload.httpBody = nil
        let task = session.uploadTask(with: upload, fromFile: file)
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    lock.withLock { pending[task.taskIdentifier] = Pending(file: file, continuation: continuation) }
                    task.resume()
                }
            } onCancel: {
                task.cancel()
            }
        } catch let error as URLError where Self.isBackgroundUnsupported(error) {
            lock.withLock { backgroundUnavailable = true }
            try? FileManager.default.removeItem(at: file)
            return try await URLSession.shared.data(for: request)
        }
    }

    private static func isBackgroundUnsupported(_ error: URLError) -> Bool {
        [.backgroundSessionInUseByAnotherProcess, .backgroundSessionRequiresSharedContainer,
         .backgroundSessionWasDisconnected].contains(error.code)
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.withLock { pending[dataTask.taskIdentifier]?.data.append(data) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        // 找不到的是上一次開 App 留下來的請求：沒有人在等，丟掉
        guard let entry = lock.withLock({ pending.removeValue(forKey: task.taskIdentifier) }) else { return }
        try? FileManager.default.removeItem(at: entry.file)
        if let error {
            entry.continuation.resume(throwing: error)
        } else if let response = task.response {
            entry.continuation.resume(returning: (entry.data, response))
        } else {
            entry.continuation.resume(throwing: URLError(.badServerResponse))
        }
    }
}
