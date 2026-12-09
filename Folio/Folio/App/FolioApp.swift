import SwiftData
import SwiftUI

@main
struct FolioApp: App {
    @State private var model = AppModel(container: AppDatabase.container)
    @AppStorage(SettingsKeys.appearance) private var appearance = AppearanceMode.system.rawValue

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model.sync)
                .environment(model.search)
                .environment(model.summaries)
                .environment(model.outbox)
                .preferredColorScheme(AppearanceMode(rawValue: appearance)?.colorScheme)
        }
        // 資料庫固定在 App 自己的 Application Support（AppDatabase.swift），不用預設的 default.store
        .modelContainer(AppDatabase.container)
    }
}

/// App 共用的服務：同步、修改佇列、搜尋、摘要。全部用同一個 main context，畫面上的 @Query 會自動更新
@MainActor
@Observable
final class AppModel {
    let search: SearchService
    let sync: SyncEngine
    let summaries: SummaryService
    let outbox: Outbox

    init(container: ModelContainer) {
        let context = container.mainContext
        search = SearchService()
        outbox = Outbox(context: context)
        sync = SyncEngine(context: context, search: search, outbox: outbox)
        summaries = SummaryService(context: context)
        SampleWorkspace.installIfNeeded(into: context)
        Task { [search, sync] in
            await search.refreshCount()
            if search.indexedCount == 0 { await sync.rebuildIndex() }
        }
    }
}
