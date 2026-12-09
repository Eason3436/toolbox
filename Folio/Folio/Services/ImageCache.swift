import Foundation
import UIKit

/// 圖片快取：存在 Caches/FolioImages/<區塊 ID>，離線也看得到。
/// Notion 代管的圖片網址約一小時失效，所以不能只靠網址；過期又沒快取時請使用者重新整理頁面。
actor ImageCache {
    static let shared = ImageCache()

    private let directory: URL = URL.cachesDirectory.appending(path: "FolioImages", directoryHint: .isDirectory)
    private var memory: [String: UIImage] = [:]
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    enum Failure: Error { case expired, failed }

    private func fileURL(_ key: String) -> URL {
        directory.appending(path: key.replacingOccurrences(of: "/", with: "_"))
    }

    func image(key: String, url: URL?, expired: Bool) async throws -> UIImage {
        if let cached = memory[key] { return cached }
        let file = fileURL(key)
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
            let prepared = await image.byPreparingForDisplay() ?? image
            memory[key] = prepared
            return prepared
        }
        guard let url else { throw Failure.failed }
        guard !expired else { throw Failure.expired }
        if let task = inFlight[key], let image = await task.value { return image }
        let task = Task<UIImage?, Never> {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
                  let image = UIImage(data: data) else { return nil }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            return await image.byPreparingForDisplay() ?? image
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        guard let result else { throw Failure.failed }
        memory[key] = result
        return result
    }

    func clear() {
        memory.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    func diskSize() -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}
