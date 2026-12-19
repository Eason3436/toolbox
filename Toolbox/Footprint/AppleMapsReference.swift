import Foundation
import MapKit
import FootprintCore

/// Apple 地圖的參考路線（MapKit 的 `MKDirections`）。
///
/// 只拿來在地圖上「暫時」畫一條參考線，讓使用者對照自己的修正：
/// - 不寫進修復結果、不進復原紀錄、不匯出到 GPX，離開那段就清掉。
///   Apple 的開發者授權條款（Attachment 6 §2.5）不允許快取或儲存地圖資料，路線幾何是否算在內條款沒寫清楚，所以一律不存。
/// - 只有開車、步行、自行車三種；MapKit 不提供大眾運輸、鐵路的路線幾何，軌道段一律用 OpenStreetMap。
/// - 呼叫前要使用者同意：只送這段兩端的座標（修正後的位置）和交通方式給 Apple，不送時間、不送其他足跡。
/// - Apple 會限制查詢次數，太頻繁會回 `loadingThrottled`。
enum AppleMapsReference {
    struct Route: Equatable {
        var segment: Int
        var leg: Int
        var coordinates: [Coordinate]
        /// Apple 預估的距離（公尺）與時間（秒），只顯示用。
        var distance: Double
        var expectedTravelTime: TimeInterval
        var transportLabel: String
    }

    struct Unavailable: LocalizedError {
        var errorDescription: String?
    }

    static func transportType(for mode: TravelMode?) -> MKDirectionsTransportType? {
        switch mode?.profile {
        case .car: return .automobile
        case .foot: return .walking
        case .bike: return .cycling
        default: return nil
        }
    }

    static func label(for type: MKDirectionsTransportType) -> String {
        switch type {
        case .walking: return "步行"
        case .cycling: return "自行車"
        default: return "開車"
        }
    }

    static func route(from a: Coordinate, to b: Coordinate, type: MKDirectionsTransportType,
                      segment: Int, leg: Int) async throws -> Route {
        let request = MKDirections.Request()
        request.source = MKMapItem(location: CLLocation(latitude: a.latitude, longitude: a.longitude), address: nil)
        request.destination = MKMapItem(location: CLLocation(latitude: b.latitude, longitude: b.longitude), address: nil)
        request.transportType = type
        request.requestsAlternateRoutes = false
        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.first else {
            throw Unavailable(errorDescription: "Apple 地圖沒有這段的\(label(for: type))路線。")
        }
        let polyline = route.polyline
        var points = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: polyline.pointCount)
        polyline.getCoordinates(&points, range: NSRange(location: 0, length: polyline.pointCount))
        return Route(segment: segment, leg: leg,
                     coordinates: points.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) },
                     distance: route.distance, expectedTravelTime: route.expectedTravelTime,
                     transportLabel: label(for: type))
    }

    /// 錯誤訊息：說清楚原因，也說明本機修復不受影響。
    static func message(for error: Error) -> String {
        if let e = error as? Unavailable, let text = e.errorDescription { return text }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain || (ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.domain == NSURLErrorDomain {
            return "沒有網路，拿不到 Apple 地圖的參考路線。本機的路網修復不受影響。"
        }
        if let mk = error as? MKError {
            switch mk.code {
            case .loadingThrottled:
                return "Apple 地圖暫時限制查詢次數，請稍後再試。"
            case .directionsNotFound, .placemarkNotFound:
                return "Apple 地圖沒有這段的路線。"
            case .serverFailure:
                return "Apple 地圖暫時無法回應（可能沒有網路）。本機的路網修復不受影響。"
            default:
                break
            }
        }
        return "拿不到 Apple 地圖的參考路線：\(error.localizedDescription)"
    }
}
