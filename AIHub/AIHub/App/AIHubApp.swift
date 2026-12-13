import SwiftUI
import HubKit

@main
struct AIHubApp: App {
    @State private var environment = AppEnvironment.make()

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environment(environment.session)
                .environment(environment.hub)
                .environment(environment.router)
                .environment(environment.connectivity)
                .environment(\.hubConfiguration, environment.configuration)
                .environment(\.isUsingFixtures, environment.isUsingFixtures)
                .modifier(FixtureAppearance(isUsingFixtures: environment.isUsingFixtures))
        }
    }
}

extension EnvironmentValues {
    @Entry var hubConfiguration = HubConfiguration(projectURL: nil, publishableKey: nil, nativeFunctionName: nil)
    /// DEBUG 的 UI 測試／預覽用虛構資料時為 true（畫面會標示「虛構資料」）。
    @Entry var isUsingFixtures = false
}

/// 只有 DEBUG 的 UI 測試會依啟動參數切深色；Release 完全照系統設定。
private struct FixtureAppearance: ViewModifier {
    let isUsingFixtures: Bool

    func body(content: Content) -> some View {
        #if DEBUG
        if isUsingFixtures, ProcessInfo.processInfo.arguments.contains("-AIHubFixtureDark") {
            content.preferredColorScheme(.dark)
        } else {
            content
        }
        #else
        content
        #endif
    }
}
