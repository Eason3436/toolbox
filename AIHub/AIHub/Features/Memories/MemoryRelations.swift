import SwiftUI
import HubKit

/// 詳情頁的「關聯」：伺服器記錄的語意關聯（同分類不算關聯）。可以新增、移除。
struct MemoryRelationsSection: View {
    let memory: MemoryRecord
    let onNotice: (HubNotice) -> Void

    @Environment(MemoryStore.self) private var store
    @State private var graph = Loadable<MemoryGraph>()
    @State private var showingLink = false
    @State private var pendingRemoval: MemoryLink?

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("關聯", systemImage: "point.3.connected.trianglepath.dotted") {
                Button {
                    showingLink = true
                } label: {
                    Label("新增", systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.borderless)
                .disabled(graph.value == nil || memory.archived || store.isWriting)
                .accessibilityIdentifier("addRelationButton")
            }
            switch graph.phase {
            case .loading:
                HStack(spacing: HubSpacing.xs) {
                    ProgressView()
                    Text("正在讀取關聯")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            case .failed(let error):
                HStack {
                    Label(error.presentation.title, systemImage: error.presentation.systemImage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if error.allowsManualRetry {
                        Button("重試") { Task { await load() } }
                            .buttonStyle(.borderless)
                    }
                }
            case .loaded(let graph):
                let links = graph.links(involving: memory.id)
                if links.isEmpty {
                    Text(memory.archived
                         ? "已封存的記憶不在圖譜裡，看不到它的關聯。"
                         : "還沒有關聯。同一個分類不代表有關聯；關聯要另外建立。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(links) { link in
                        MemoryRelationRow(link: link, memoryID: memory.id, graph: graph) {
                            pendingRemoval = link
                        }
                        if link.id != links.last?.id {
                            Divider()
                        }
                    }
                }
                if graph.truncated {
                    Text("圖譜只回傳前 \(MemoryGraph.nodeLimit) 筆記憶，關聯可能沒有全部列出。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .hubCard()
        .task(id: store.changeToken) { await load() }
        .sheet(isPresented: $showingLink) {
            if let value = graph.value {
                MemoryLinkSheet(source: memory, graph: value, onSaved: onNotice)
            }
        }
        .confirmationDialog(
            "移除這個關聯？",
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { link in
            Button("移除關聯", role: .destructive) {
                Task { await unlink(link) }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("只拿掉這條關聯，兩筆記憶都會保留。")
        }
    }

    private func load() async {
        graph.isLoading = true
        do throws(HubAPIError) {
            graph.succeed(try await store.relationGraph())
        } catch {
            if case .cancelled = error {
                graph.isLoading = false
                return
            }
            graph.fail(error)
        }
    }

    private func unlink(_ link: MemoryLink) async {
        let outcome = await store.unlink(MemoryLinkRequest(link: link))
        if let notice = HubNotice.from(outcome, success: "已移除關聯", successMessage: "兩筆記憶都保留，只拿掉了這條關聯。", subject: "關聯") {
            onNotice(notice)
        }
    }
}

/// 一條關聯：方向說法＋另一筆記憶（點了打開它）＋移除。
struct MemoryRelationRow: View {
    let link: MemoryLink
    let memoryID: String
    let graph: MemoryGraph
    let remove: () -> Void

    var body: some View {
        let otherID = link.other(than: memoryID)
        let other = graph.node(id: otherID)
        HStack(spacing: HubSpacing.s) {
            NavigationLink(value: MemoryRoute(id: otherID, title: other?.displayTitle ?? "記憶")) {
                HStack(spacing: HubSpacing.s) {
                    Image(systemName: link.relation.systemImage)
                        .foregroundStyle(.tint)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(phrase)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(other?.displayTitle ?? "（不在圖譜裡的記憶）")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: remove) {
                Image(systemName: "minus.circle")
                    .foregroundStyle(.red)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("移除這個關聯")
        }
        .accessibilityElement(children: .contain)
    }

    private var phrase: String {
        if !link.isDirected {
            return "\(link.relation.label)（雙向）"
        }
        return link.source == memoryID
            ? "這筆記憶\(link.relation.forwardPhrase)"
            : "這筆記憶\(link.relation.backwardPhrase)"
    }
}

/// 新增關聯：選類型、方向、目標記憶。
struct MemoryLinkSheet: View {
    let source: MemoryRecord
    let graph: MemoryGraph
    let onSaved: (HubNotice) -> Void

    @Environment(MemoryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var relation: MemoryRelation = .related
    @State private var reversed = false
    @State private var target: String?
    @State private var search = ""
    @State private var notice: HubNotice?
    @State private var isSaving = false

    private var candidates: [MemoryGraphNode] {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return graph.nodes
            .filter { $0.id != source.id }
            .filter { node in
                text.isEmpty
                    || node.displayTitle.localizedCaseInsensitiveContains(text)
                    || (node.memoryKey?.localizedCaseInsensitiveContains(text) ?? false)
            }
            .sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
    }

    private var request: MemoryLinkRequest? {
        guard let target else { return nil }
        if relation.isDirectedByDefault, reversed {
            return MemoryLinkRequest(source: target, target: source.id, relation: relation)
        }
        return MemoryLinkRequest(source: source.id, target: target, relation: relation)
    }

    private var isDuplicate: Bool {
        guard let request else { return false }
        let candidate = MemoryLink(source: request.source, target: request.target, relation: request.relation)
        return graph.links.contains { $0.id == candidate.id }
    }

    private func title(of id: String) -> String {
        if id == source.id { return source.displayTitle }
        return graph.node(id: id)?.displayTitle ?? "記憶"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("關聯類型", selection: $relation) {
                        ForEach(MemoryRelation.supported, id: \.self) { relation in
                            Label(relation.label, systemImage: relation.systemImage).tag(relation)
                        }
                    }
                    if relation.isDirectedByDefault {
                        Toggle("對調方向", isOn: $reversed)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(relation.explanation)
                        if let request {
                            Text("「\(title(of: request.source))」\(relation.forwardPhrase)「\(title(of: request.target))」")
                                .fontWeight(.medium)
                        }
                        if isDuplicate {
                            Text("這個關聯已經存在。")
                                .foregroundStyle(.orange)
                        }
                    }
                }

                Section {
                    if candidates.isEmpty {
                        Text(search.isEmpty ? "圖譜裡沒有其他記憶。" : "找不到符合的記憶。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(candidates) { node in
                        Button {
                            target = node.id
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(node.displayTitle)
                                        .foregroundStyle(.primary)
                                    HStack(spacing: 6) {
                                        MemoryVisibilityBadge(visibility: node.visibility)
                                        if let scope = node.scope {
                                            Text(graph.group(scope: scope)?.displayTitle ?? scope)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                Spacer()
                                if target == node.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                        .accessibilityLabel("已選")
                                }
                            }
                        }
                        .accessibilityAddTraits(target == node.id ? .isSelected : [])
                    }
                } header: {
                    Text("連到哪一筆記憶")
                } footer: {
                    if graph.truncated {
                        Text("只列出圖譜回傳的前 \(MemoryGraph.nodeLimit) 筆；找不到的話先用搜尋縮小範圍。")
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜尋記憶標題")
            .navigationTitle("新增關聯")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("建立") {
                            Task { await save() }
                        }
                        .disabled(request == nil || isDuplicate)
                        .accessibilityIdentifier("confirmLinkButton")
                    }
                }
            }
            .hubNotice($notice)
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func save() async {
        guard let request else { return }
        isSaving = true
        let outcome = await store.link(request)
        isSaving = false
        switch outcome {
        case .saved:
            onSaved(HubNotice(tone: .success, title: "已建立關聯", message: "伺服器已確認，關聯與圖譜已重新讀取。"))
            dismiss()
        case .abandoned:
            dismiss()
        case .conflict, .failed:
            notice = HubNotice.from(outcome, success: "", successMessage: "", subject: "關聯")
        }
    }
}
