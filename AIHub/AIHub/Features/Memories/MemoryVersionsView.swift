import SwiftUI
import HubKit

/// 一筆記憶的歷史版本（伺服器的 versions，新到舊）。
struct MemoryVersionsView: View {
    let route: MemoryVersionsRoute

    @Environment(MemoryStore.self) private var store
    @State private var detail = Loadable<MemoryDetail>()

    var body: some View {
        List {
            if case .loaded(let detail) = detail.phase {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(detail.memory.displayTitle)
                            .font(.headline)
                        Text("還原會建立一個新版本，內容換成舊版，分享範圍維持目前的設定；原本的每個版本都會保留。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    ForEach(detail.versions) { version in
                        NavigationLink(value: MemoryVersionRoute(memoryID: route.memoryID, revision: version.revision)) {
                            MemoryVersionLine(summary: version, isCurrent: version.revision == detail.currentRevision)
                        }
                        .accessibilityIdentifier("memoryVersionRow")
                    }
                } header: {
                    Text("\(detail.versions.count) 個版本")
                } footer: {
                    Text("時間與作者都是伺服器的紀錄；沒有紀錄的不會補上。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            switch detail.phase {
            case .loading:
                ProgressView("正在讀取版本")
            case .failed(let error):
                HubErrorState(error: error) { await load() }
            case .loaded(let detail):
                if detail.versions.isEmpty {
                    HubEmptyState(title: "沒有版本紀錄", systemImage: "clock.arrow.circlepath", message: "伺服器沒有回傳這筆記憶的歷史版本。")
                }
            }
        }
        .navigationTitle("歷史版本")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: store.changeToken) { await load() }
    }

    private func load() async {
        detail.isLoading = true
        do throws(HubAPIError) {
            detail.succeed(try await store.detail(id: route.memoryID))
        } catch {
            if case .cancelled = error {
                detail.isLoading = false
                return
            }
            detail.fail(error)
        }
    }
}

/// 某個版本的內容，可以和目前版本比較、還原成這個版本。
struct MemoryVersionView: View {
    let route: MemoryVersionRoute

    @Environment(MemoryStore.self) private var store
    @State private var version = Loadable<MemoryDetail>()
    @State private var current = Loadable<MemoryDetail>()
    @State private var showingDiff = false
    @State private var confirmRestore = false
    @State private var notice: HubNotice?

    var body: some View {
        ScrollView {
            switch version.phase {
            case .loading:
                HubLoadingPlaceholder(text: "正在讀取第 \(route.revision) 版")
            case .failed(let error):
                HubErrorState(error: error) { await load() }
                    .containerRelativeFrame(.vertical) { length, _ in length * 0.7 }
            case .loaded(let detail):
                content(detail)
            }
        }
        .background(Color.hubBackground)
        .navigationTitle("第 \(route.revision) 版")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: store.changeToken) { await load() }
        .safeAreaInset(edge: .bottom) {
            restoreBar
        }
        .confirmationDialog("還原成第 \(route.revision) 版？", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("還原") {
                Task { await restore() }
            }
            .accessibilityIdentifier("confirmRestoreButton")
            Button("取消", role: .cancel) {}
        } message: {
            Text(restoreMessage)
        }
        .hubNotice($notice)
    }

    private var currentRevision: Int? {
        current.value?.memory.revision
    }

    private var restoreMessage: String {
        let visibility = current.value?.memory.visibility?.label ?? "目前的設定"
        return "會建立一個新版本，內容換成第 \(route.revision) 版；分享範圍維持「\(visibility)」。原本的每個版本都會保留。"
    }

    private var restoreBlocker: String? {
        guard let memory = current.value?.memory else { return "正在讀取目前版本" }
        if memory.editable == false { return MemoryEditability.notEditable.reason }
        if memory.archived { return "已封存的記憶要先解除封存才能還原。" }
        guard let revision = memory.revision else { return MemoryEditability.missingRevision.reason }
        if revision == route.revision { return "這就是目前的版本。" }
        if version.value?.version == nil { return "伺服器沒有回傳這個版本的內容，無法確認要還原成什麼。" }
        return nil
    }

    @ViewBuilder
    private var restoreBar: some View {
        if version.value != nil, current.value != nil {
            VStack(spacing: 6) {
                if let blocker = restoreBlocker {
                    Text(blocker)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else {
                    Button {
                        confirmRestore = true
                    } label: {
                        if store.isWriting {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else {
                            Label("還原成這個版本", systemImage: "arrow.uturn.backward")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(store.isWriting)
                    .accessibilityIdentifier("restoreVersionButton")
                }
            }
            .padding(.horizontal, HubSpacing.m)
            .padding(.vertical, HubSpacing.xs)
        }
    }

    private func content(_ detail: MemoryDetail) -> some View {
        VStack(alignment: .leading, spacing: HubSpacing.m) {
            VStack(alignment: .leading, spacing: HubSpacing.s) {
                Text(detail.shownTitle.isEmpty ? "未命名記憶" : detail.shownTitle)
                    .font(.title3.weight(.semibold))
                HubFlowLayout(spacing: 6) {
                    HubBadge(text: "第 \(route.revision) 版", systemImage: "number")
                    if route.revision == currentRevision {
                        HubBadge(text: "目前版本", systemImage: "checkmark", tint: .green)
                    }
                    MemoryVisibilityBadge(visibility: detail.shownVisibility)
                }
                if let summary = detail.summary(for: route.revision) {
                    MemoryVersionLine(summary: summary, isCurrent: route.revision == currentRevision)
                }
                if detail.shownVisibility != nil, detail.shownVisibility != current.value?.memory.visibility {
                    Text("這個版本當時的分享範圍是「\(detail.shownVisibility?.label ?? "")」；還原時會維持目前的「\(current.value?.memory.visibility?.label ?? "")」。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .hubCard()

            if detail.version == nil {
                Label("伺服器沒有回傳這個版本的內容，下面顯示的是目前版本。", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }

            if let tags = detail.shownTags, !MemoryTags.split(tags).isEmpty {
                MemoryTagList(tags: MemoryTags.split(tags))
                    .hubCard()
            }

            if let currentContent = current.value?.memory.content, let shown = detail.shownContent, route.revision != currentRevision {
                Toggle(isOn: $showingDiff) {
                    Label("和目前版本比較", systemImage: "plus.forwardslash.minus")
                }
                .hubCard(padding: HubSpacing.s)
                if showingDiff {
                    MemoryDiffView(diff: RevisionDiff.diff(old: shown, new: currentContent), oldLabel: "第 \(route.revision) 版", newLabel: "目前版本")
                }
            }

            VStack(alignment: .leading, spacing: HubSpacing.s) {
                HubSectionHeader("正文", systemImage: "text.alignleft")
                if let shown = detail.shownContent, !shown.isEmpty {
                    MarkdownView(shown)
                } else {
                    Text("這個版本沒有正文。")
                        .foregroundStyle(.secondary)
                }
            }
            .hubCard()
        }
        .padding(.horizontal, HubSpacing.m)
        .padding(.bottom, HubSpacing.l)
    }

    private func load() async {
        version.isLoading = true
        current.isLoading = true
        let old = await fetch(revision: route.revision)
        let new = await fetch(revision: nil)
        apply(old, to: &version)
        apply(new, to: &current)
    }

    private func fetch(revision: Int?) async -> Result<MemoryDetail, HubAPIError> {
        do throws(HubAPIError) {
            return .success(try await store.detail(id: route.memoryID, revision: revision))
        } catch {
            return .failure(error)
        }
    }

    private func apply(_ result: Result<MemoryDetail, HubAPIError>, to state: inout Loadable<MemoryDetail>) {
        switch result {
        case .success(let value):
            state.succeed(value)
        case .failure(.cancelled):
            state.isLoading = false
        case .failure(let error):
            state.fail(error)
        }
    }

    private func restore() async {
        guard restoreBlocker == nil, let revision = currentRevision else { return }
        let outcome = await store.restore(MemoryRestoreRequest(memoryID: route.memoryID, expectedRevision: revision, revision: route.revision))
        notice = HubNotice.from(
            outcome,
            success: "已還原成第 \(route.revision) 版的內容",
            successMessage: "伺服器建立了新版本，分享範圍沒有改變。",
            subject: "記憶"
        )
    }
}

/// 兩個版本正文的差異（逐行／逐句）。
struct MemoryDiffView: View {
    let diff: RevisionDiff.TextDiff
    let oldLabel: String
    let newLabel: String

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.xs) {
            HStack(spacing: HubSpacing.s) {
                Label("\(diff.removedCount)", systemImage: "minus")
                    .foregroundStyle(.red)
                Label("\(diff.insertedCount)", systemImage: "plus")
                    .foregroundStyle(.green)
                Spacer()
                Text("紅色只在\(oldLabel)、綠色只在\(newLabel)")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            if !diff.hasChanges {
                Text("正文沒有差異。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(diff.lines) { line in
                        diffLine(line)
                    }
                }
            }
        }
        .hubCard()
    }

    @ViewBuilder
    private func diffLine(_ line: RevisionDiff.Line) -> some View {
        switch line.change {
        case .inserted:
            Text("+ " + line.text)
                .font(.callout.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.14))
                .accessibilityLabel("新增：\(line.text)")
        case .removed:
            Text("− " + line.text)
                .font(.callout.monospaced())
                .strikethrough(color: .red.opacity(0.5))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.12))
                .accessibilityLabel("刪除：\(line.text)")
        default:
            Text("  " + line.text)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
