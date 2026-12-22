import SwiftUI
import HubKit

@main
struct AIHubApp: App {
    var body: some Scene {
        WindowGroup {
            EnvironmentHost()
        }
    }
}

/// 擁有 AppEnvironment，把各個 store 放進 environment。後端設定改了就用新設定重建。
private struct EnvironmentHost: View {
    @State private var environment = AppEnvironment.make()

    var body: some View {
        AppRootView()
            .environment(environment.session)
            .environment(environment.hub)
            .environment(environment.memories)
            .environment(environment.taskCenter)
            .environment(environment.memoryAccess)
            .environment(environment.router)
            .environment(environment.connectivity)
            .environment(environment.backend)
            .environment(\.hubConfiguration, environment.configuration)
            .environment(\.backendProbe, environment.probe)
            .environment(\.isUsingFixtures, environment.isUsingFixtures)
            // 換後端設定時整個畫面樹重建，不留舊專案的狀態。
            .id(ObjectIdentifier(environment))
            .modifier(FixtureAppearance(isUsingFixtures: environment.isUsingFixtures))
            .onChange(of: environment.backend.configuration) {
                environment = environment.rebuilt()
            }
    }
}

extension EnvironmentValues {
    @Entry var hubConfiguration = HubConfiguration(projectURL: nil, publishableKey: nil, nativeFunctionName: nil)
    /// DEBUG 的 UI 測試／預覽用虛構資料時為 true（畫面會標示「虛構資料」）。
    @Entry var isUsingFixtures = false
    /// 檢查後端設定用；App 一定會注入，預設值只給預覽。
    @Entry var backendProbe: BackendProbe? = nil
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
