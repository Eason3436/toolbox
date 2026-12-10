import AtmosCore
import CoreLocation
import MapKit

/// 定位（使用中才定位，不在背景追蹤）＋找所在鄉鎮。
@MainActor
final class Locator: NSObject, CLLocationManagerDelegate {
    static let shared = Locator()

    private let manager = CLLocationManager()
    private var waiters: [CheckedContinuation<CLLocation?, Never>] = []
    private var authWaiters: [CheckedContinuation<Void, Never>] = []

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var status: CLAuthorizationStatus { manager.authorizationStatus }
    var isDenied: Bool { status == .denied || status == .restricted }

    /// 拿一次位置（最多等 15 秒）；沒權限或失敗回傳 nil。
    func locate() async -> CLLocation? {
        if status == .notDetermined {
            await withCheckedContinuation { c in
                authWaiters.append(c)
                manager.requestWhenInUseAuthorization()
            }
        }
        guard status == .authorizedWhenInUse || status == .authorizedAlways else { return nil }
        if let last = manager.location, -last.timestamp.timeIntervalSinceNow < 120, last.horizontalAccuracy < 1000 {
            return last
        }
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            self?.finish(self?.manager.location)
        }
        defer { timeout.cancel() }
        return await withCheckedContinuation { c in
            waiters.append(c)
            manager.requestLocation()
        }
    }

    private func finish(_ location: CLLocation?) {
        let list = waiters
        waiters = []
        list.forEach { $0.resume(returning: location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let loc = locations.last
        Task { @MainActor in self.finish(loc) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.manager.authorizationStatus != .notDetermined else { return }
            let list = self.authWaiters
            self.authWaiters = []
            list.forEach { $0.resume() }
        }
    }

    /// 座標 → 鄉鎮：先用反向地理編碼的地址比對名稱（邊界附近比較準），失敗才用最近的代表點。
    func town(for location: CLLocation) async -> Town? {
        if let request = MKReverseGeocodingRequest(location: location),
           let item = try? await request.mapItems.first,
           let address = item.address?.fullAddress,
           let town = TownDirectory.match(address: address) {
            return town
        }
        let c = Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        return TownDirectory.nearest(to: c)
    }
}
