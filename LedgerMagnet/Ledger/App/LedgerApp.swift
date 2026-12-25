import SwiftUI
import SwiftData

@main
struct LedgerApp: App {
    init() {
        Store.seedIfNeeded()
        CategoryStyle.migrateIfNeeded()
        LedgerShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            ThemedRoot()
        }
        .modelContainer(Store.container)
    }
}

/// 套用使用者選的主要色到整個 App
struct ThemedRoot: View {
    @AppStorage(Theme.key) private var themeRaw = "rose"

    var body: some View {
        let c: Color = Theme.color(for: themeRaw)
        RootView()
            .tint(c)
            .accentColor(c)
            // 磁力特別版：讀磁力計、畫磁鐵光暈
            .modifier(MagnetLifecycle())
    }
}

enum AppTab: String, CaseIterable, Hashable {
    case accounts, entries, analysis, bills, assets

    var symbol: String {
        switch self {
        case .accounts: "house.fill"
        case .entries: "list.bullet.rectangle.portrait.fill"
        case .analysis: "chart.pie.fill"
        case .bills: "calendar.badge.clock"
        case .assets: "briefcase.fill"
        }
    }

    var label: String {
        switch self {
        case .accounts: "首頁"
        case .entries: "明細"
        case .analysis: "分析"
        case .bills: "規劃"
        case .assets: "資產"
        }
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = AppTab(rawValue: UserDefaults.standard.string(forKey: HomeLayout.startTabKey) ?? "") ?? .accounts
    @State private var showAdd = false
    private let lock = AppLock.shared
    @State private var openResult: String?
    @State private var shortcutResult: String?

    var body: some View {
        // 系統原生 Liquid Glass 分頁列（按住可以左右拖曳切換）；新增是浮在分頁列右上方的小按鈕
        TabView(selection: $tab) {
            ForEach(AppTab.allCases, id: \.self) { t in
                // 分頁列只顯示圖示，不顯示文字
                Tab(value: t) {
                    page(t)
                } label: {
                    Image(systemName: t.symbol)
                        .accessibilityLabel(Text(t.label))
                }
            }
        }
        .environment(\.openAddEntry, { start in
            addStart = start
            showAdd = true
        })
        .overlay(alignment: .bottomTrailing) {
            AddFloatingButton { start in addStart = start; showAdd = true }
                .padding(.trailing, 20)
                .padding(.bottom, 64)
                .ignoresSafeArea(.keyboard)
        }
        // 系統字級調很大時，卡片裡的字也不會跟著無限放大
        .dynamicTypeSize(...DynamicTypeSize.large)
        .selectionHaptic(trigger: tab)
        .sheet(isPresented: $showAdd) {
            // 一般的整頁卡片滑上／滑下：往下拉時整張卡片跟著手指走，不會縮成小方塊、內容也不會被裁掉
            addSheet
                .environment(\.entrySavedHandler, { summary in
                    // 表單直接消失（不滑下去），換成卡片吸進動態島的動畫
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) { showAdd = false }
                    savedSummary = summary
                })
                .dynamicTypeSize(...DynamicTypeSize.large)
                // 底色交給系統的卡片形狀畫（四角圓角），往下拉時底部不會露出直角
                .presentationBackground(Palette.background)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(38)
                .presentationBackgroundInteraction(.disabled)
        }
        .overlay {
            if let s = savedSummary {
                IslandSuckView(summary: s) { savedSummary = nil }
                    .id(s.id)
            }
        }
        .overlay {
            // 鎖定畫面在自己的視窗（AppLock），這層只擋冷啟動時視窗還沒出現的那一下
            if lock.isLocked { Palette.background.ignoresSafeArea().accessibilityHidden(true) }
        }
        // 用通知不用 scenePhase：要在系統拍 App 切換器的快照之前就蓋好
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            lock.lockIfEnabled()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active:
                lock.activate()
                BillService.processAutoPay(context: context)
                // 全家／FamilyMart、萊爾富／Hi-Life 統一成同一個店名
                BrandLogo.normalizeTitles(in: context)
                // 舊的「只有品牌名／地址」分店，查出真正的店名
                Task { await BranchMatcher.refineAll(context: context) }
                CloudSync.run()
                // 裝在 LiveContainer 時，捷徑動作會把記帳請求放進收件匣
                Task {
                    let msgs = await LiveContainerInbox.process()
                    if !msgs.isEmpty { shortcutResult = msgs.joined(separator: "\n") }
                }
            default:
                break
            }
        }
        .onOpenURL { url in
            openResult = FileImport.handle(url)
        }
        .alert("匯入", isPresented: Binding(get: { openResult != nil }, set: { if !$0 { openResult = nil } })) {
            Button("好") { openResult = nil }
        } message: {
            Text(openResult ?? "")
        }
        .alert("捷徑記帳", isPresented: Binding(get: { shortcutResult != nil }, set: { if !$0 { shortcutResult = nil } })) {
            Button("好") { shortcutResult = nil }
        } message: {
            Text(shortcutResult ?? "")
        }
    }

    @ViewBuilder
    private func page(_ t: AppTab) -> some View {
        switch t {
        case .accounts: AccountsView()
        case .entries: LedgerListView()
        case .analysis: NavigationStack { SpendingInsightView() }
        case .bills: BillsView()
        case .assets: AssetsView()
        }
    }

    @State private var savedSummary: SavedEntrySummary?
    @State private var addStart: AddStart = .normal

    @ViewBuilder
    private var addSheet: some View {
        if addStart != .normal {
            EntryEditor(entry: nil, start: addStart)
        } else {
            switch tab {
            case .bills: BillEditor(bill: nil)
            case .assets: AssetEditor(asset: nil)
            default: EntryEditor(entry: nil)
            }
        }
    }
}

/// 分頁列右上方的小玻璃 ＋：點開再選要怎麼記
struct AddFloatingButton: View {
    var action: (AddStart) -> Void
    @State private var bounce = 0

    var body: some View {
        Menu {
            Button("記一筆", systemImage: "square.and.pencil") { pick(.normal) }
            Button("一句話記帳", systemImage: "text.bubble") { pick(.sentence) }
            Button("掃發票", systemImage: "doc.viewfinder") { pick(.scan) }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .semibold))
                .symbolEffect(.bounce, value: bounce)
                .foregroundStyle(.primary)
                .frame(width: 52, height: 52)
                .contentShape(.circle)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .magnetic(1.6)
        .accessibilityLabel("新增")
    }

    private func pick(_ start: AddStart) {
        Haptics.shared.press()
        bounce += 1
        action(start)
    }
}
