import Foundation

/// 文件從選取到寫入帳本的狀態。畫面、動畫和寫入都看這一個值。
///
/// 沒有 `uploading`：文字辨識和整理都在 iPhone 上做，文件不會上傳，不顯示一個不存在的階段。
enum DocumentProcessingState: Equatable, Sendable {
    case idle
    /// 讀檔、做縮圖
    case preparing
    /// 辨識文字（照片）或讀取內容（檔案）
    case scanning
    /// 把內容整理成交易
    case extracting
    /// 結果出來了，等使用者確認
    case reviewing
    case saving
    case completed
    case failed
    case cancelled

    /// 還在處理：動畫持續循環、可以取消、不能再開始一次
    var isProcessing: Bool {
        switch self {
        case .preparing, .scanning, .extracting: true
        case .idle, .reviewing, .saving, .completed, .failed, .cancelled: false
        }
    }

    /// 哪些狀態可以接著變成 `next`；不合理的轉換（例如取消後才回來的結果）一律擋掉
    func canMove(to next: DocumentProcessingState) -> Bool {
        switch (self, next) {
        case (.idle, .preparing), (.failed, .preparing), (.cancelled, .preparing), (.completed, .preparing): true
        case (.preparing, .scanning), (.scanning, .extracting): true
        case (.preparing, .reviewing), (.scanning, .reviewing), (.extracting, .reviewing): true
        case (.preparing, .failed), (.scanning, .failed), (.extracting, .failed): true
        case (.preparing, .cancelled), (.scanning, .cancelled), (.extracting, .cancelled), (.reviewing, .cancelled): true
        case (.reviewing, .saving), (.saving, .completed): true
        // 寫入失敗：資料庫已復原，回到確認畫面，不用重新辨識
        case (.saving, .reviewing): true
        default: false
        }
    }
}
