#if DEBUG
import Foundation

/// UI 測試用環境變數給虛構的照片或檔案；正式版（Release）沒有這段
enum UITestSupport {
    static var photo: Data? { file("LEDGER_UITEST_PHOTO").flatMap { try? Data(contentsOf: $0) } }
    static var importFile: URL? { file("LEDGER_UITEST_FILE") }

    private static func file(_ key: String) -> URL? {
        ProcessInfo.processInfo.environment[key].map { URL(filePath: $0) }
    }
}
#endif
