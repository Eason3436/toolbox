import SwiftUI
import HubKit

/// 記憶：目前 API 只有 Hub 記憶總數（overview 的 memory_count）。記憶正文還沒開放，不用假內容填充。
struct MemoriesView: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HubSpacing.l) {
                switch hub.overview.phase {
                case .loading:
                    VStack(alignment: .leading, spacing: HubSpacing.s) {
                        HubSkeletonBlock(width: 132, height: 16)
                        HubSkeletonBlock(width: 96, height: 48, radius: 12)
                        HubSkeletonBlock(height: 12)
                        HubSkeletonBlock(width: 180, height: 12)
                    }
                    .hubCard()
                    .hubShimmer()
                    .hubSkeletonAccessibility("正在讀取記憶總數")
                case .failed(let error):
                    HubErrorState(error: error) { await hub.refreshOverview() }
                        .containerRelativeFrame(.vertical) { length, _ in length * 0.7 }
                case .loaded(let overview):
                    OverviewStatusBanners()
                    countCard(overview.memoryCount)
                    notAvailableCard
                    HubFreshnessFooter(capturedAt: overview.capturedAt, fetchedAt: hub.overview.fetchedAt)
                }
            }
            .padding(.horizontal, HubSpacing.m)
            .padding(.bottom, HubSpacing.l)
        }
        .background(Color.hubBackground)
        .navigationTitle("記憶")
        .refreshable { await hub.refreshOverview() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HubRefreshButton()
            }
        }
    }

    private func countCard(_ count: Int?) -> some View {
        VStack(alignment: .leading, spacing: HubSpacing.xs) {
            Label("Hub 記憶總數", systemImage: "brain")
                .font(.headline)
                .foregroundStyle(.pink)
            Text(count.map { $0.formatted() } ?? "—")
                .font(.system(size: 48, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(count ?? 0)))
                .hubAnimation(value: count)
            Text(count == nil
                 ? "伺服器這次沒有提供記憶總數。"
                 : "這是整個 Hub 的記憶數量，不是只屬於你的私人記憶。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .hubCard()
        .accessibilityElement(children: .combine)
    }

    private var notAvailableCard: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            Label("記憶內容尚未開放", systemImage: "lock.doc")
                .font(.headline)
            Text("目前的管理 API 提供總覽、工作區詳情與 Agent 管理，還不能查詢記憶正文。等安全的查詢端點通過授權與資料隔離測試後，這裡才會顯示記憶內容、來源與歷史。在那之前，App 不會用範例內容填充這個頁面。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("之後的階段")
                .font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                PlannedRow(text: "在授權範圍內搜尋記憶")
                PlannedRow(text: "查看來源與歷史版本")
                PlannedRow(text: "編輯或停用記憶")
            }
        }
        .hubCard()
    }
}

/// 規劃中的功能（純文字，不是按鈕）。
struct PlannedRow: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "clock")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .accessibilityLabel("規劃中：\(text)")
    }
}
