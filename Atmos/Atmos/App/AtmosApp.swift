import AtmosCore
import SwiftUI

@main
struct AtmosApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var model = AppModel.shared
    @State private var places = PlaceStore.shared
    @State private var keys = Keys.shared

    init() {
        // 台灣的天氣：時間一律用台灣時間顯示（出國或模擬器時區不同時，日出、逐時才不會錯位）
        NSTimeZone.default = Taipei.timeZone
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(places)
                .environment(keys)
                .onOpenURL { model.handle(url: $0) }
                .task { model.becameActive() }
                .environment(\.timeZone, Taipei.timeZone)
        }
        .onChange(of: phase) { _, new in
            switch new {
            case .active: model.becameActive()
            case .background: model.resignActive()
            default: break
            }
        }
    }
}

/// 2.0 起沒有分頁列：首頁本身就是整個 App（雷達、地點清單、設定都從首頁底部打開）。
struct RootView: View {
    var body: some View {
        HomeView()
    }
}
