import SwiftUI
import HubKit

/// 比較兩個版本：在 iPhone 上逐段／逐句比對，新增與刪除都有圖示和文字標示。不修改任何版本。
@MainActor
@Observable
final class RevisionCompareModel {
    let workspaceID: UUID
    var base: Int
    var target: Int
    let availableRevisions: [Int]
    private(set) var diff: SnapshotDiff?
    private(set) var missingRevision: Int?
    private(set) var error: HubAPIError?
    private(set) var isLoading = false

    init(route: CompareRoute) {
        workspaceID = route.workspaceID
        base = route.base
        target = route.target
        availableRevisions = route.availableRevisions.sorted(by: >)
    }

    struct Pair: Hashable {
        var base: Int
        var target: Int
    }

    var pair: Pair { Pair(base: base, target: target) }

    func load(using hub: HubStore) async {
        let requested = pair
        isLoading = true
        error = nil
        missingRevision = nil
        do {
            async let baseDetail = hub.fetchDetailOrCached(id: workspaceID, revision: requested.base)
            async let targetDetail = hub.fetchDetailOrCached(id: workspaceID, revision: requested.target)
            let (baseResult, targetResult) = try await (baseDetail, targetDetail)
            guard requested == pair, !Task.isCancelled else { return }
            guard let baseVersion = baseResult.version else {
                missingRevision = requested.base
                diff = nil
                isLoading = false
                return
            }
            guard let targetVersion = targetResult.version else {
                missingRevision = requested.target
                diff = nil
                isLoading = false
                return
            }
            // 長草稿的比較放到背景，不卡畫面。
            let computed = await Task.detached(priority: .userInitiated) {
                SnapshotDiff(base: baseVersion, target: targetVersion)
            }.value
            guard requested == pair else { return }
            diff = computed
            isLoading = false
        } catch {
            guard requested == pair else { return }
            isLoading = false
            let apiError = (error as? HubAPIError) ?? .network(code: -1)
            if apiError != .cancelled {
                self.error = apiError
            }
        }
    }

    func swap() {
        (base, target) = (target, base)
    }
}

extension HubStore {
    /// 歷史版本不會變：有快取就直接用。
    func fetchDetailOrCached(id: UUID, revision: Int) async throws -> WorkspaceDetail {
        if let cached = cachedDetail(id: id, revision: revision) { return cached }
        return try await fetchDetail(id: id, revision: revision)
    }
}

struct RevisionCompareView: View {
    @Environment(HubStore.self) private var hub
    @State private var model: RevisionCompareModel
    let title: String

    init(route: CompareRoute) {
        title = route.title
        _model = State(initialValue: RevisionCompareModel(route: route))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: HubSpacing.m) {
                content
            }
            .padding(.horizontal, HubSpacing.m)
            .padding(.bottom, HubSpacing.l)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color.hubBackground)
        .navigationTitle("比較版本")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            ComparePicker(model: model)
                .padding(.horizontal, HubSpacing.m)
                .padding(.bottom, HubSpacing.xs)
        }
        .task(id: model.pair) {
            await model.load(using: hub)
        }
        .sensoryFeedback(.selection, trigger: model.pair)
    }

    @ViewBuilder
    private var content: some View {
        if let error = model.error {
            HubErrorState(error: error) { await model.load(using: hub) }
                .padding(.top, HubSpacing.l * 2)
        } else if model.base == model.target {
            HubEmptyState(title: "選了同一個版本", systemImage: "equal.circle", message: "請選兩個不同的版本來比較。")
        } else if let missing = model.missingRevision {
            HubEmptyState(title: "第 \(missing) 版沒有內容", systemImage: "doc", message: "找不到這個版本的快照，無法比較。")
        } else if let diff = model.diff, diff.baseRevision == model.base, diff.targetRevision == model.target {
            CompareSummary(title: title, diff: diff)
            if !diff.hasChanges {
                HubEmptyState(title: "內容相同", systemImage: "checkmark.circle", message: "這兩個版本的草稿、要求、參考資料與待辦都一樣。")
                    .hubCard()
            }
            DiffSection(title: "完整草稿", systemImage: "doc.text", diff: diff.draft, collapsesUnchanged: true)
            DiffSection(title: "本版摘要", systemImage: "text.alignleft", diff: diff.summary, collapsesUnchanged: false)
            DiffSection(title: "要求", systemImage: "list.bullet.clipboard", diff: diff.requirements, collapsesUnchanged: false)
            DiffSection(title: "參考資料", systemImage: "link", diff: diff.sources, collapsesUnchanged: false)
            DiffSection(title: "待辦", systemImage: "checklist", diff: diff.nextSteps, collapsesUnchanged: false)
        } else {
            HubLoadingPlaceholder(text: "正在比較第 \(model.base) 版與第 \(model.target) 版…")
        }
    }
}

private struct CompareSummary: View {
    let title: String
    let diff: SnapshotDiff

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.xs) {
            Text(title)
                .font(.headline)
            Text("第 \(diff.baseRevision) 版 → 第 \(diff.targetRevision) 版")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: HubSpacing.m) {
                Label("新增 \(diff.totalInserted)", systemImage: "plus.circle.fill")
                    .foregroundStyle(.green)
                Label("刪除 \(diff.totalRemoved)", systemImage: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .font(.subheadline.weight(.medium))
            .padding(.top, 2)
            if diff.baseRevision > diff.targetRevision {
                Text("目前是從新版比到舊版：「新增」是舊版才有、新版已經沒有的內容。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text("逐段比較；較長的段落再依句子比較。")
                .font(.footnote)
                .foregroundStyle(.tertiary)
        }
        .hubCard()
        .accessibilityElement(children: .combine)
    }
}

private struct DiffSection: View {
    let title: String
    let systemImage: String
    let diff: RevisionDiff.TextDiff
    let collapsesUnchanged: Bool
    @State private var expanded = false

    var body: some View {
        if diff.hasChanges {
            VStack(alignment: .leading, spacing: HubSpacing.xs) {
                HubSectionHeader(title, systemImage: systemImage) {
                    HStack(spacing: HubSpacing.xs) {
                        if diff.insertedCount > 0 {
                            Text("+\(diff.insertedCount)").foregroundStyle(.green)
                        }
                        if diff.removedCount > 0 {
                            Text("−\(diff.removedCount)").foregroundStyle(.red)
                        }
                    }
                    .font(.subheadline.monospacedDigit())
                    .accessibilityLabel("新增 \(diff.insertedCount)，刪除 \(diff.removedCount)")
                }
                ForEach(segments) { segment in
                    switch segment.kind {
                    case .lines(let lines):
                        ForEach(lines) { line in
                            DiffLineView(line: line)
                        }
                    case .collapsed(let count):
                        Button {
                            withAnimation(.snappy) { expanded = true }
                        } label: {
                            Label("\(count) 段未變更", systemImage: "ellipsis")
                                .font(.footnote)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityHint("展開未變更的段落")
                    }
                }
            }
            .hubCard()
        }
    }

    struct Segment: Identifiable {
        enum Kind {
            case lines([RevisionDiff.Line])
            case collapsed(Int)
        }
        let id: Int
        let kind: Kind
    }

    /// 連續超過 3 段沒變的內容收起來，只留前後各 1 段當上下文。
    private var segments: [Segment] {
        guard collapsesUnchanged, !expanded else {
            return [Segment(id: 0, kind: .lines(diff.lines))]
        }
        var result: [Segment] = []
        var buffer: [RevisionDiff.Line] = []
        var unchangedRun: [RevisionDiff.Line] = []
        var nextID = 0

        func flushRun(isEnd: Bool, isStart: Bool) {
            guard !unchangedRun.isEmpty else { return }
            let keepBefore = isStart ? 0 : 1
            let keepAfter = isEnd ? 0 : 1
            if unchangedRun.count > keepBefore + keepAfter + 2 {
                buffer.append(contentsOf: unchangedRun.prefix(keepBefore))
                result.append(Segment(id: nextID, kind: .lines(buffer)))
                nextID += 1
                buffer = []
                result.append(Segment(id: nextID, kind: .collapsed(unchangedRun.count - keepBefore - keepAfter)))
                nextID += 1
                buffer.append(contentsOf: unchangedRun.suffix(keepAfter))
            } else {
                buffer.append(contentsOf: unchangedRun)
            }
            unchangedRun = []
        }

        var sawChange = false
        for line in diff.lines {
            if line.change == .unchanged {
                unchangedRun.append(line)
            } else {
                flushRun(isEnd: false, isStart: !sawChange)
                sawChange = true
                buffer.append(line)
            }
        }
        flushRun(isEnd: true, isStart: !sawChange)
        if !buffer.isEmpty {
            result.append(Segment(id: nextID, kind: .lines(buffer)))
        }
        return result
    }
}

private struct DiffLineView: View {
    let line: RevisionDiff.Line

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HubSpacing.xs) {
            Image(systemName: symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(line.text)
                .font(.subheadline)
                .strikethrough(line.change == .removed, color: .red.opacity(0.7))
                .foregroundStyle(line.change == .unchanged ? .secondary : .primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, HubSpacing.xs)
        .background(background, in: RoundedRectangle(cornerRadius: HubRadius.chip, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var symbol: String {
        switch line.change {
        case .inserted: return "plus"
        case .removed: return "minus"
        case .unchanged: return "equal"
        }
    }

    private var tint: Color {
        switch line.change {
        case .inserted: return .green
        case .removed: return .red
        case .unchanged: return Color(uiColor: .tertiaryLabel)
        }
    }

    private var background: Color {
        switch line.change {
        case .inserted: return Color.green.opacity(0.12)
        case .removed: return Color.red.opacity(0.10)
        case .unchanged: return .clear
        }
    }

    private var accessibilityText: String {
        switch line.change {
        case .inserted: return "新增：\(line.text)"
        case .removed: return "刪除：\(line.text)"
        case .unchanged: return "未變更：\(line.text)"
        }
    }
}

/// 底部的浮動玻璃控制：選擇要比較的兩個版本。
private struct ComparePicker: View {
    @Bindable var model: RevisionCompareModel

    var body: some View {
        GlassEffectContainer(spacing: HubSpacing.xs) {
            HStack(spacing: HubSpacing.xs) {
                revisionMenu(title: "舊", selection: $model.base)
                Button {
                    withAnimation(.snappy) { model.swap() }
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel("對調兩個版本")
                revisionMenu(title: "新", selection: $model.target)
            }
        }
    }

    private func revisionMenu(title: String, selection: Binding<Int>) -> some View {
        Menu {
            Picker(title, selection: selection) {
                ForEach(model.availableRevisions, id: \.self) { revision in
                    Text("第 \(revision) 版").tag(revision)
                }
            }
        } label: {
            VStack(spacing: 0) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("第 \(selection.wrappedValue) 版")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule())
        .accessibilityLabel("\(title)版本：第 \(selection.wrappedValue) 版")
    }
}
