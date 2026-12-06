import SwiftUI

struct RootView: View {
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSettings.self) private var settings
    @Environment(ProcessingQueue.self) private var queue
    @Environment(\.scenePhase) private var scenePhase
    @State private var theme = ThemeStore.shared
    @State private var askConsent = false

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.tab) {
            Tab("今天", systemImage: "sparkles", value: Router.Tab.today) {
                TodayView()
            }
            Tab("課堂", systemImage: "captions.bubble", value: Router.Tab.lecture) {
                LectureHomeView()
            }
            Tab("紀錄", systemImage: "calendar", value: Router.Tab.history) {
                HistoryView()
            }
            Tab("設定", systemImage: "gearshape", value: Router.Tab.settings) {
                SettingsView()
            }
        }
        .tint(Theme.accent)
        .environment(theme)
        .preferredColorScheme(theme.appearance.scheme)
        .sensoryFeedback(.selection, trigger: router.tab)
        // 「減少動態效果」開啟時，彈性與位移動畫改成短暫淡入淡出
        .transaction { transaction in
            if reduceMotion, transaction.animation != nil { transaction.animation = .easeInOut(duration: 0.15) }
        }
        .sheet(isPresented: $router.showQuickRecap) {
            QuickRecapSheet()
        }
        // 用 Claude 又開著自動校正：第一次送逐字稿前先問
        .correctionConsent(isPresented: $askConsent) { queue.kick(summaries: true) }
        .onAppear(perform: checkConsent)
        .onChange(of: scenePhase) { if scenePhase == .active { checkConsent() } }
        .onChange(of: settings.aiCorrection) { checkConsent() }
    }

    private func checkConsent() {
        if AIConfig.usesClaude, settings.aiCorrection, CorrectionConsent.answer == nil { askConsent = true }
    }
}
