import SwiftData
import SwiftUI

/// 首頁：每日總覽，不是頁面清單。日期、問候、搜尋入口、最近編輯、最近瀏覽、收藏
struct HomeView: View {
    var openSearch: () -> Void

    @Environment(SyncEngine.self) private var sync
    @Environment(\.openRoute) private var openRoute
    @Environment(\.zoomNamespace) private var zoom
    @AppStorage(SettingsKeys.displayName) private var displayName = ""

    @Query(filter: #Predicate<PageRecord> { $0.kindRaw == "page" }, sort: \PageRecord.lastEditedTime, order: .reverse)
    private var pages: [PageRecord]
    @Query(filter: #Predicate<PageRecord> { $0.isFavorite }, sort: \PageRecord.favoriteOrder)
    private var favorites: [PageRecord]

    private var recentEdits: [PageRecord] {
        Array(pages.lazy.filter { !$0.isDatabaseRow }.prefix(5))
    }

    private var recentViews: [PageRecord] {
        pages.filter { $0.lastViewedAt != nil }
            .sorted { ($0.lastViewedAt ?? .distantPast) > ($1.lastViewedAt ?? .distantPast) }
            .prefix(5)
            .map { $0 }
    }

    private var isSample: Bool { !sync.isConnected && pages.contains(where: \.isSample) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                header
                askField
                if isSample { SampleBanner() }
                if !favorites.isEmpty { favoritesSection }
                section("最近編輯", pages: recentEdits)
                if !recentViews.isEmpty { section("最近瀏覽", pages: recentViews) }
                if pages.isEmpty { emptyState }
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .refreshable { await sync.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { SyncStatusView() }
        }
        .navigationTitle("")
        .toolbarTitleDisplayMode(.inline)
    }

    private var header: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 4) {
                Text(context.date, format: .dateTime.month().day().weekday(.wide))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(greeting(at: context.date))
                    .font(Typography.pageTitle)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .padding(.top, 8)
    }

    private func greeting(at date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        let base = switch hour {
        case 5..<11: "早安"
        case 11..<14: "午安"
        case 14..<18: "午後好"
        default: "晚上好"
        }
        let name = displayName.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? base + "。" : "\(base)，\(name)。"
    }

    private var askField: some View {
        Button(action: openSearch) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                Text("搜尋你的筆記")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("搜尋你的筆記")
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: Metrics.rowSpacing) {
            SectionTitle("收藏")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(favorites) { page in
                        let route = Route.record(page, zoom: true)
                        Button { openRoute(route) } label: {
                            FavoriteChip(page: page)
                        }
                        .buttonStyle(.plain)
                        .zoomSource(route, in: zoom)
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollClipDisabled()
        }
    }

    private func section(_ title: String, pages: [PageRecord]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(title)
            ForEach(pages) { page in
                let route = Route.record(page, zoom: true)
                Button { openRoute(route) } label: {
                    PageRow(page: page, showsTime: true)
                }
                .buttonStyle(.plain)
                .zoomSource(route, in: zoom)
                .contextMenu { PageContextMenu(page: page) }
                if page.notionID != pages.last?.notionID { Divider().padding(.leading, 40) }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("還沒有頁面").font(.headline)
            Text(sync.isConnected ? "在 Notion 把頁面分享給整合後，下拉重新整理。" : "到設定連接 Notion。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }
}

struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }
}

private struct FavoriteChip: View {
    let page: PageRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageIcon(page: page, size: 22)
            Text(page.displayTitle)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(width: 136, height: 96, alignment: .topLeading)
        .background(.fill.quinary, in: .rect(cornerRadius: Metrics.corner))
        .contentShape(.rect(cornerRadius: Metrics.corner))
    }
}

/// 示範資料提示
struct SampleBanner: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "info.circle")
            Text("目前顯示的是示範資料。到「設定 › Notion」連接自己的工作區。")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
