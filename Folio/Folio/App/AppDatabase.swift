import Foundation
import SwiftData

/// App 的資料庫：固定放在 App 自己的 Application Support，檔名 Folio.store。
///
/// 不用 SwiftData 預設的 default.store：預設會放進 App Group，在 LiveContainer 裡就是 LiveContainer 的 App Group，
/// 所有用預設資料庫的 App 共用同一個檔案，輪流打開會互相把資料表遷移掉。
enum AppDatabase {
    static let schema = Schema([
        PageRecord.self,
        BlockRecord.self,
        SummaryRecord.self,
        PendingOperation.self,
    ])

    static let container: ModelContainer = make()

    static var storeURL: URL {
        URL.applicationSupportDirectory.appending(path: "Folio.store")
    }

    private static func make() -> ModelContainer {
        let fm = FileManager.default
        try? fm.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        let config = ModelConfiguration(schema: schema, url: storeURL)
        if let container = try? ModelContainer(for: schema, configurations: config) {
            return container
        }
        // 打不開：舊檔改名留著，開新的。快取都能從 Notion 重新同步；還沒送出的修改留在舊檔裡，不會被覆寫
        moveAside(storeURL)
        if let container = try? ModelContainer(for: schema, configurations: config) {
            return container
        }
        return try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
    }

    /// 預覽、測試用的記憶體資料庫
    @MainActor
    static func inMemory() -> ModelContainer {
        try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
    }

    private static func moveAside(_ url: URL) {
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let base = url.deletingPathExtension().path(percentEncoded: false)
        for suffix in ["", "-wal", "-shm"] {
            let from = URL(filePath: url.path(percentEncoded: false) + suffix)
            guard fm.fileExists(atPath: from.path(percentEncoded: false)) else { continue }
            try? fm.moveItem(at: from, to: URL(filePath: "\(base)-broken-\(stamp).store\(suffix)"))
        }
    }
}
