import Foundation
import HubKit

/// 畫面資料的狀態：有沒有值、何時取得、是否正在讀取、最近一次錯誤。
/// 有舊資料又更新失敗時兩者並存，畫面顯示舊資料＋「上次更新」提示。
struct Loadable<Value> {
    var value: Value?
    var fetchedAt: Date?
    var isLoading = false
    var error: HubAPIError?

    enum Phase {
        case loading
        case failed(HubAPIError)
        case loaded(Value)
    }

    /// 沒有資料時要顯示讀取中或錯誤；有資料就顯示資料（錯誤另外以提示列呈現）。
    var phase: Phase {
        if let value { return .loaded(value) }
        if let error { return .failed(error) }
        return .loading
    }

    mutating func succeed(_ value: Value, at date: Date = .now) {
        self.value = value
        fetchedAt = date
        error = nil
        isLoading = false
    }

    mutating func fail(_ error: HubAPIError) {
        self.error = error
        isLoading = false
    }

    mutating func reset() {
        self = Loadable()
    }
}
