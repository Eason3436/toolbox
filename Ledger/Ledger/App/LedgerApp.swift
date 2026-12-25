import SwiftUI
import SwiftData
import LocalAuthentication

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
    @AppStorage("lockEnabled") private var lockEnabled = false
    @State private var tab: AppTab = AppTab(rawValue: UserDefaults.standard.string(forKey: HomeLayout.startTabKey) ?? "") ?? .accounts
    /// 要開的新增表單。跟開啟方式綁在一起：分成兩個狀態時，第一次打開會拿到舊的方式，變成一般表單
    private struct AddRequest: Identifiable {
        let id = UUID()
        var start: AddStart
    }
    @State private var addRequest: AddRequest?
    @State private var locked = UserDefaults.standard.bool(forKey: "lockEnabled")
    @State private var openResult: String?
    /// 從「檔案」或「分享」打開的備份檔：先看預覽，確認後才寫入
    @State private var openedDocument: DocumentSource?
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
            addRequest = AddRequest(start: start)
        })
        .overlay(alignment: .bottomTrailing) {
            AddFloatingButton { start in addRequest = AddRequest(start: start) }
                .padding(.trailing, 20)
                .padding(.bottom, 64)
                .ignoresSafeArea(.keyboard)
        }
        // 系統字級調很大時，卡片裡的字也不會跟著無限放大
        .dynamicTypeSize(...DynamicTypeSize.large)
        .selectionHaptic(trigger: tab)
        .sheet(item: $addRequest) { request in
            // 一般的整頁卡片滑上／滑下：往下拉時整張卡片跟著手指走，不會縮成小方塊、內容也不會被裁掉
            addSheet(request.start)
                .environment(\.entrySavedHandler, { summary in
                    // 表單直接消失（不滑下去），換成卡片吸進動態島的動畫
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) { addRequest = nil }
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
            if locked { LockView { locked = false } .transition(.opacity) }
        }
        .animation(.easeInOut(duration: 0.25), value: locked)
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active:
                BillService.processAutoPay(context: context)
                // 全家／FamilyMart、萊爾富／Hi-Life 統一成同一個店名
                BrandLogo.normalizeTitles(in: context)
                // 舊的「只有品牌名／地址」分店，查出真正的店名
                Task { await BranchMatcher.refineAll(context: context) }
                CloudSync.run()
                // 自己的 Supabase（給 AI 分析用，只傳去識別的欄位）
                Task { await LedgerCloud.run() }
                // 裝在 LiveContainer 時，捷徑動作會把記帳請求放進收件匣
                Task {
                    let msgs = await LiveContainerInbox.process()
                    if !msgs.isEmpty { shortcutResult = msgs.joined(separator: "\n") }
                }
            case .background:
                if lockEnabled { locked = true }
                LedgerCloud.runInBackground()
            default:
                break
            }
        }
        .onOpenURL { url in
            do {
                openedDocument = try DocumentSource.importing(url, fallback: .cashewBackup)
            } catch {
                openResult = error.localizedDescription
            }
        }
        // 鎖定時先不打開：卡片會蓋在鎖定畫面上面，預覽裡看得到帳本的內容
        .sheet(item: Binding(get: { locked ? nil : openedDocument }, set: { openedDocument = $0 })) { source in
            DocumentImportView(source: source)
                .dynamicTypeSize(...DynamicTypeSize.large)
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

    @ViewBuilder
    private func addSheet(_ start: AddStart) -> some View {
        if start != .normal {
            EntryEditor(entry: nil, start: start)
        } else {
            switch tab {
            case .bills: BillEditor(bill: nil)
            case .assets: AssetEditor(asset: nil)
            default: EntryEditor(entry: nil)
            }
        }
    }
}

/// Face ID 鎖定畫面
struct LockView: View {
    var onUnlock: () -> Void
    @State private var error: String?

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(.secondary)
                Text("記帳已鎖定").font(.title2.weight(.semibold))
                Button {
                    authenticate()
                } label: {
                    Label("用 Face ID 解鎖", systemImage: "faceid")
                        .padding(.horizontal, 10).padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .onAppear(perform: authenticate)
    }

    private func authenticate() {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            onUnlock()
            return
        }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解鎖記帳") { ok, e in
            DispatchQueue.main.async {
                if ok { onUnlock() } else { error = e?.localizedDescription }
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
            if DocumentCameraView.isSupported {
                Button("拍發票", systemImage: "doc.viewfinder") { pick(.camera) }
            }
            Button("選照片記帳", systemImage: "photo") { pick(.scan) }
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
        .accessibilityLabel("新增")
    }

    private func pick(_ start: AddStart) {
        Haptics.shared.press()
        bounce += 1
        action(start)
    }
}
