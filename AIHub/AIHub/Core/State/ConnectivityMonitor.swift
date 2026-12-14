import Foundation
import Network
import Observation

/// 網路狀態。離線時畫面不顯示「已同步」，並標示上次更新時間。
@MainActor
@Observable
final class ConnectivityMonitor {
    private(set) var isOnline = true

    @ObservationIgnored private var monitor: NWPathMonitor?

    func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        // 明確標 @Sendable：這個 closure 在背景 queue 執行，不能被推斷成 MainActor 隔離。
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in
                self?.isOnline = online
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.eason3436.aihub.connectivity"))
        self.monitor = monitor
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
    }
}
