import SwiftUI
import HubKit

/// 記憶詳情：權限、來源、標籤、Markdown 正文、關聯、版本，以及編輯／封存。
/// 每次寫入後（`changeToken` 改變）重新讀取，畫面永遠是伺服器上的狀態。
struct MemoryDetailView: View {
    let route: MemoryRoute

    @Environment(MemoryStore.self) private var store
    @Environment(MemoryAccessStore.self) private var access
    @Environment(\.openURL) private var openURL
    @Environment(\.memoryPath) private var memoryPath
    @State private var detail = Loadable<MemoryDetail>()
    @State private var editing: EditingMemory?
    @State private var showingVersions = false
    @State private var archiveTarget: Bool?
    @State private var moveTarget: MemoryMoveTarget?
    @State private var notice: HubNotice?

    var body: some View {
        ScrollView {
            switch detail.phase {
            case .loading:
                MemoryDetailSkeleton()
            case .failed(let error):
                HubErrorState(error: error) { await load() }
                    .containerRelativeFrame(.vertical) { length, _ in length * 0.7 }
            case .loaded(let detail):
                content(detail)
            }
        }
        .background(Color.hubBackground)
        .navigationTitle(detail.value?.memory.displayTitle ?? route.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                actionsMenu
            }
        }
        .task(id: store.changeToken) { await load() }
        .task { await access.loadIfNeeded() }
        .sheet(item: $moveTarget) { target in
            MemoryMoveView(target: target) { outcome in
                notice = .from(outcome, success: "已移動", successMessage: "內容、版本與關聯都沒有改變。", subject: "記憶")
            }
        }
        .navigationDestination(isPresented: $showingVersions) {
            MemoryVersionsView(route: MemoryVersionsRoute(memoryID: route.id))
        }
        .sheet(item: $editing) { current in
            MemoryEditorView(mode: .edit(current.detail)) { result, _ in
                notice = HubNotice(
                    tone: .success,
                    title: "已儲存",
                    message: result.revision.map { "伺服器已確認，現在是第 \($0) 版。" } ?? "伺服器已確認，畫面已重新讀取。"
                )
            }
        }
        .confirmationDialog(
            archiveTarget == true ? "封存這筆記憶？" : "解除封存？",
            isPresented: Binding(get: { archiveTarget != nil }, set: { if !$0 { archiveTarget = nil } }),
            titleVisibility: .visible,
            presenting: archiveTarget
        ) { archived in
            Button(archived ? "封存" : "解除封存", role: archived ? ButtonRole.destructive : nil) {
                Task { await setArchived(archived) }
            }
            .accessibilityIdentifier("confirmArchiveButton")
            Button("取消", role: .cancel) {}
        } message: { archived in
            Text(archived
                 ? "封存後不會出現在一般列表與圖譜，可以在「已封存」找到並解除封存。不會永久刪除。"
                 : "解除封存後，這筆記憶會回到一般列表與圖譜。")
        }
        .hubNotice($notice)
    }

    // MARK: - 內容

    private func content(_ detail: MemoryDetail) -> some View {
        let memory = detail.memory
        return VStack(alignment: .leading, spacing: HubSpacing.m) {
            if let error = self.detail.error {
                HubStaleBanner(title: error.presentation.title, detail: "顯示的是上次讀到的內容。", systemImage: error.presentation.systemImage) {
                    await load()
                }
            }
            header(detail)
            if let reason = memory.editability.reason {
                Label(reason, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            sourceCard(memory)
            if !memory.tagList.isEmpty {
                VStack(alignment: .leading, spacing: HubSpacing.xs) {
                    HubSectionHeader("搜尋標籤", systemImage: "number")
                    MemoryTagList(tags: memory.tagList)
                }
                .hubCard()
            }
            bodyCard(memory)
            MemoryRelationsSection(memory: memory) { notice = $0 }
            versionsCard(detail)
            if let fetchedAt = self.detail.fetchedAt {
                HubTimestampText(fetchedAt, prefix: "這台 iPhone 取得於 ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, HubSpacing.m)
        .padding(.bottom, HubSpacing.l)
    }

    private func header(_ detail: MemoryDetail) -> some View {
        let memory = detail.memory
        return VStack(alignment: .leading, spacing: HubSpacing.s) {
            Text(memory.displayTitle)
                .font(.title2.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("memoryDetailTitle")
            HubFlowLayout(spacing: 6) {
                MemoryVisibilityBadge(visibility: memory.visibility)
                if let library = access.library(memory.libraryID) {
                    HubBadge(text: library.name, systemImage: library.systemImage)
                        .accessibilityLabel("記憶庫：\(library.name)")
                        .accessibilityIdentifier("memoryLibraryBadge")
                }
                if let scope = memory.scope {
                    MemoryScopeBadge(title: store.scopeTitle(scope))
                }
                if memory.archived {
                    HubBadge(text: "已封存", systemImage: "archivebox", tint: .orange)
                }
                if let revision = detail.currentRevision {
                    HubBadge(text: "第 \(revision) 版", systemImage: "number")
                }
            }
            if let visibility = memory.visibility {
                Text(visibility.explanation)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let updated = memory.updatedAt {
                    Text("最後更新：\(HubTime.dateTime(updated))")
                } else {
                    Text("伺服器沒有提供更新時間")
                }
                if let created = memory.createdAt {
                    Text("建立：\(HubTime.dateTime(created))")
                }
                if let archivedAt = memory.archivedAt {
                    Text("封存於：\(HubTime.dateTime(archivedAt))")
                }
                if let key = memory.memoryKey {
                    Text("記憶鍵：\(key)")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .hubCard()
    }

    @ViewBuilder
    private func sourceCard(_ memory: MemoryRecord) -> some View {
        VStack(alignment: .leading, spacing: HubSpacing.xs) {
            HubSectionHeader("原始來源", systemImage: memory.source?.isNotion == true ? "doc.text" : "link")
            if let source = memory.source {
                if let url = source.url {
                    Button {
                        openURL(url)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.isNotion ? "在 Notion 開啟" : "開啟原始來源")
                                    .font(.body.weight(.medium))
                                Text(source.label)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.forward.square")
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("openSourceButton")
                } else {
                    Text("來源：\(source.label)（伺服器沒有提供連結）")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("伺服器沒有提供這筆記憶的原始來源。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .hubCard()
    }

    @ViewBuilder
    private func bodyCard(_ memory: MemoryRecord) -> some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("正文", systemImage: "text.alignleft")
            if let content = memory.content {
                if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("這筆記憶沒有正文。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    MarkdownView(content)
                        .accessibilityIdentifier("memoryContent")
                }
            } else {
                Text("伺服器這次沒有回傳正文。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .hubCard()
    }

    private func versionsCard(_ detail: MemoryDetail) -> some View {
        NavigationLink(value: MemoryVersionsRoute(memoryID: detail.memory.id)) {
            HStack {
                Label("歷史版本", systemImage: "clock.arrow.circlepath")
                    .font(.body.weight(.medium))
                Spacer()
                Text(detail.versions.isEmpty ? "伺服器沒有回傳" : "\(detail.versions.count) 個版本")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .hubCard()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("memoryVersionsLink")
    }

    // MARK: - 動作

    private var actionsMenu: some View {
        let memory = detail.value?.memory
        return Menu {
            if let current = detail.value {
                Button("編輯", systemImage: "pencil") {
                    editing = EditingMemory(detail: current)
                }
                .disabled(MemoryEditorView.editBlocker(for: current) != nil)
                .accessibilityIdentifier("editMemoryButton")
                Button("歷史版本", systemImage: "clock.arrow.circlepath") {
                    if let memoryPath {
                        memoryPath.wrappedValue.append(MemoryVersionsRoute(memoryID: route.id))
                    } else {
                        showingVersions = true
                    }
                }
                .accessibilityIdentifier("showVersionsButton")
                if let url = current.memory.source?.url {
                    Button(current.memory.source?.isNotion == true ? "在 Notion 開啟" : "開啟原始來源", systemImage: "arrow.up.forward.square") {
                        openURL(url)
                    }
                }
                if let memory, access.state.value != nil, let target = MemoryMoveTarget([memory]) {
                    Button("移動到其他記憶庫", systemImage: "folder") { moveTarget = target }
                        .accessibilityIdentifier("moveMemoryButton")
                }
                Divider()
                if let memory, memory.editable != false, memory.revision != nil {
                    if memory.archived {
                        Button("解除封存", systemImage: "tray.and.arrow.up") {
                            archiveTarget = false
                        }
                    } else {
                        Button("封存", systemImage: "archivebox", role: .destructive) {
                            archiveTarget = true
                        }
                        .accessibilityIdentifier("archiveMemoryButton")
                    }
                }
            }
        } label: {
            if store.isWriting {
                ProgressView()
            } else {
                Image(systemName: "ellipsis.circle")
            }
        }
        .disabled(detail.value == nil || store.isWriting)
        .accessibilityLabel("記憶動作")
        .accessibilityIdentifier("memoryActionsMenu")
    }

    private func load() async {
        detail.isLoading = true
        do throws(HubAPIError) {
            detail.succeed(try await store.detail(id: route.id))
        } catch {
            if case .cancelled = error {
                detail.isLoading = false
                return
            }
            detail.fail(error)
        }
    }

    private func setArchived(_ archived: Bool) async {
        guard let memory = detail.value?.memory, let revision = memory.revision else { return }
        let outcome = await store.archive(MemoryArchiveRequest(memoryID: memory.id, expectedRevision: revision, archived: archived))
        notice = HubNotice.from(
            outcome,
            success: archived ? "已封存" : "已解除封存",
            successMessage: archived ? "這筆記憶已移到「已封存」，可以隨時解除封存。" : "這筆記憶已回到一般列表與圖譜。",
            subject: "記憶"
        )
    }
}

/// 讀取中的骨架。
private struct MemoryDetailSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.m) {
            VStack(alignment: .leading, spacing: HubSpacing.s) {
                HubSkeletonBlock(width: 220, height: 24)
                HStack {
                    HubSkeletonBlock(width: 60, height: 18, radius: 9)
                    HubSkeletonBlock(width: 80, height: 18, radius: 9)
                }
                HubSkeletonBlock(width: 160, height: 12)
            }
            .hubCard()
            VStack(alignment: .leading, spacing: HubSpacing.s) {
                ForEach(0..<6, id: \.self) { index in
                    HubSkeletonBlock(width: index == 5 ? 140 : nil, height: 14)
                }
            }
            .hubCard()
        }
        .padding(.horizontal, HubSpacing.m)
        .hubShimmer()
        .hubSkeletonAccessibility("正在讀取記憶")
    }
}

/// 編輯 Sheet 的項目（用記憶 id 當識別）。
struct EditingMemory: Identifiable {
    let detail: MemoryDetail
    var id: String { detail.memory.id }
}
