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

struct RootView: View {
    @Environment(PlaceStore.self) private var places
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            Tab("今日", systemImage: "cloud.sun") {
                TodayView()
            }
            Tab("地點", systemImage: "list.bullet") {
                PlacesView()
            }
            Tab("設定", systemImage: "gearshape") {
                SettingsView()
            }
        }
        .onChange(of: places.selectedID) { model.selectionChanged() }
    }
}
