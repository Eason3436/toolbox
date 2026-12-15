import SwiftUI
import HubKit

/// 工作區詳情：像讀文件一樣。預設最新版，可切換歷史版本（唯讀）並比較兩版。
struct WorkspaceDetailView: View {
    let route: WorkspaceRoute

    @Environment(HubStore.self) private var hub
    @State private var model: WorkspaceDetailModel

    init(route: WorkspaceRoute) {
        self.route = route
        _model = State(initialValue: WorkspaceDetailModel(workspaceID: route.id))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: HubSpacing.l) {
                    content(proxy: proxy)
                }
                .padding(.horizontal, HubSpacing.m)
                .padding(.bottom, HubSpacing.l)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .background(Color.hubBackground)
        }
        .navigationTitle(model.state.value?.workspace.displayTitle ?? route.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .refreshable { await model.load(using: hub, force: true) }
        .task(id: model.selectedRevision) {
            await model.load(using: hub)
        }
        .sensoryFeedback(.selection, trigger: model.selectedRevision)
    }

    @ViewBuilder
    private func content(proxy: ScrollViewProxy) -> some View {
        switch model.state.phase {
        case .loading:
            WorkspaceDetailSkeleton()
                .hubSkeletonAccessibility(model.selectedRevision.map { "正在讀取第 \($0) 版" } ?? "正在讀取工作區")
        case .failed(let error):
            HubErrorState(error: error) { await model.load(using: hub, force: true) }
                .padding(.top, HubSpacing.l * 2)
        case .loaded(let detail):
            if let error = model.state.error {
                HubStaleBanner(
                    title: "無法更新：\(error.presentation.title)",
                    detail: model.state.fetchedAt.map { "顯示的是 \(HubTime.relative($0))取得的內容" },
                    systemImage: error.presentation.systemImage
                ) {
                    await model.load(using: hub, force: true)
                }
            }
            WorkspaceHeader(detail: detail, isHistory: model.isViewingHistory, latestRevision: model.latestRevision)
                .id("top")
            if model.isViewingHistory {
                HistoryBanner(revision: detail.version?.revision) {
                    model.selectedRevision = nil
                }
            } else {
                WorkspaceContinuationCard(continuation: WorkspaceContinuation(detail: detail))
            }
            if let version = detail.version {
                SnapshotSections(snapshot: version.snapshot)
            } else {
                HubEmptyState(
                    title: "還沒有草稿",
                    systemImage: "doc",
                    message: detail.versions.isEmpty
                        ? "這個工作區還沒有任何 checkpoint。"
                        : "找不到這個版本的內容。"
                )
                .hubCard()
            }
            if !detail.versions.isEmpty {
                RevisionTimeline(
                    detail: detail,
                    shownRevision: detail.version?.revision,
                    isTruncated: detail.isHistoryTruncated
                ) { revision in
                    model.selectedRevision = revision == model.latestRevision ? nil : revision
                    withAnimation(.snappy) { proxy.scrollTo("top", anchor: .top) }
                }
                if let pair = model.defaultComparePair() {
                    NavigationLink(value: CompareRoute(
                        workspaceID: route.id,
                        title: detail.workspace.displayTitle,
                        base: pair.base,
                        target: pair.target,
                        availableRevisions: detail.versions.map(\.revision)
                    )) {
                        Label("比較第 \(pair.base) 版與第 \(pair.target) 版", systemImage: "arrow.left.arrow.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .accessibilityIdentifier("compareButton")
                }
            }
            WorkspaceRelatedTasksCard(workspaceID: detail.workspace.id)
            WorkspaceManagementNote()
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Task { await model.load(using: hub, force: true) }
            } label: {
                if model.state.isLoading {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .disabled(model.state.isLoading)
            .accessibilityLabel(model.state.isLoading ? "正在更新" : "更新")
        }
        ToolbarItem(placement: .topBarTrailing) {
            if let detail = model.state.value, detail.versions.count > 1 {
                Menu {
                    Picker("版本", selection: $model.selectedRevision) {
                        ForEach(detail.versions) { version in
                            Text(menuTitle(for: version, latest: detail.latestRevision))
                                .tag(version.revision == detail.latestRevision ? Int?.none : Int?.some(version.revision))
                        }
                    }
                } label: {
                    Label("版本", systemImage: "clock.arrow.circlepath")
                }
            }
        }
    }

    private func menuTitle(for version: VersionSummary, latest: Int?) -> String {
        let agent = AgentIdentity(version.actor).displayName
        let suffix = version.revision == latest ? "（最新）" : ""
        return "第 \(version.revision) 版\(suffix)・\(agent)"
    }
}

private struct WorkspaceHeader: View {
    let detail: WorkspaceDetail
    let isHistory: Bool
    let latestRevision: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            Text(detail.workspace.displayTitle)
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            FlowRow {
                if detail.workspace.visibility.isPrivate {
                    HubBadge(text: "私人", systemImage: "lock.fill")
                } else {
                    HubBadge(text: detail.workspace.visibility.label, systemImage: "person.2")
                }
                HubBadge(text: detail.workspace.syncMode.label, systemImage: detail.workspace.syncMode.systemImage)
                if let revision = detail.version?.revision {
                    HubBadge(
                        text: isHistory ? "第 \(revision) 版・歷史" : "第 \(revision) 版・最新",
                        systemImage: isHistory ? "clock.arrow.circlepath" : "checkmark.seal",
                        tint: isHistory ? .orange : .secondary
                    )
                }
            }
            if let version = detail.version {
                HStack(spacing: HubSpacing.xs) {
                    HubAgentLabel(version.actor)
                    if let created = version.createdAt {
                        HubTimestampText(created, prefix: "保存於 ")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                if let parent = detail.parentRevision(of: version.revision) {
                    Text("接續第 \(parent) 版")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Text(detail.workspace.syncMode.explanation)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HistoryBanner: View {
    let revision: Int?
    let backToLatest: () -> Void

    var body: some View {
        HStack(spacing: HubSpacing.s) {
            Image(systemName: "eye")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("你正在看第 \(revision ?? 0) 版。歷史版本只能閱讀，不能修改。")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("回到最新", action: backToLatest)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
        }
        .padding(HubSpacing.s)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: HubRadius.inner, style: .continuous))
    }
}

/// 簡單的換行排列（大字級時膠囊自動換行）。
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
