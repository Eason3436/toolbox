import SwiftUI

@main
struct AtmosApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var model = AppModel.shared
    @State private var places = PlaceStore.shared
    @State private var keys = Keys.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(places)
                .environment(keys)
                .onOpenURL { model.handle(url: $0) }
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
