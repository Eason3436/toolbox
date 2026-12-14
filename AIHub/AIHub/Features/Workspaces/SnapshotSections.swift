import SwiftUI
import HubKit

/// 快照內容：摘要、完整草稿、要求、參考資料、待辦。內容只顯示，不執行、不自動開啟連結。
struct SnapshotSections: View {
    let snapshot: WorkspaceSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.m) {
            if snapshot.isMalformed {
                HubStaleBanner(title: "快照格式不符", detail: "伺服器回傳的快照不是預期的格式，以下只顯示能讀出的部分。", systemImage: "doc.badge.gearshape")
            }
            if !snapshot.summary.isEmpty {
                SnapshotCard(title: "本版摘要", systemImage: "text.alignleft") {
                    Text(snapshot.summary)
                        .font(.body)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            SnapshotCard(title: "完整草稿", systemImage: "doc.text") {
                if snapshot.draft.isEmpty {
                    Text("這個版本沒有草稿正文。")
                        .foregroundStyle(.secondary)
                } else {
                    Text(snapshot.draft)
                        .font(.body)
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !snapshot.requirements.isEmpty {
                SnapshotCard(title: "要求", systemImage: "list.bullet.clipboard", count: snapshot.requirements.count) {
                    BulletList(items: snapshot.requirements.map(\.displayText), symbol: "smallcircle.filled.circle")
                }
            }
            if !snapshot.sources.isEmpty {
                SnapshotCard(title: "參考資料", systemImage: "link", count: snapshot.sources.count) {
                    VStack(alignment: .leading, spacing: HubSpacing.s) {
                        ForEach(Array(snapshot.sources.enumerated()), id: \.offset) { _, source in
                            SourceRow(source: source)
                        }
                    }
                }
            }
            if !snapshot.nextSteps.isEmpty {
                SnapshotCard(title: "待辦", systemImage: "checklist", count: snapshot.nextSteps.count) {
                    BulletList(items: snapshot.nextSteps.map(\.displayText), symbol: "circle")
                }
            }
            if !snapshot.otherFields.isEmpty {
                SnapshotCard(title: "其他欄位", systemImage: "curlybraces") {
                    VStack(alignment: .leading, spacing: HubSpacing.xs) {
                        ForEach(snapshot.otherFields.keys.sorted(), id: \.self) { key in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(key).font(.caption.monospaced()).foregroundStyle(.secondary)
                                Text(snapshot.otherFields[key]?.displayText ?? "")
                                    .font(.subheadline)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct SnapshotCard<Content: View>: View {
    let title: String
    let systemImage: String
    var count: Int?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader(title, systemImage: systemImage) {
                if let count {
                    Text("\(count) 項")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            content
        }
        .hubCard()
    }
}

private struct BulletList: View {
    let items: [String]
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.xs) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: HubSpacing.xs) {
                    Image(systemName: symbol)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(item)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// 參考資料：只有 http／https 會變成可點的連結，由使用者點選才開啟。
private struct SourceRow: View {
    let source: JSONValue

    var body: some View {
        if let url = source.safeExternalURL {
            Link(destination: url) {
                HStack(alignment: .firstTextBaseline, spacing: HubSpacing.xs) {
                    Image(systemName: "arrow.up.right.square")
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(for: url))
                            .multilineTextAlignment(.leading)
                        Text(url.host() ?? url.absoluteString)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityHint("在瀏覽器開啟 \(url.host() ?? "")")
        } else {
            HStack(alignment: .firstTextBaseline, spacing: HubSpacing.xs) {
                Image(systemName: "doc.plaintext")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(source.displayText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func title(for url: URL) -> String {
        if case .object(let object) = source,
           let title = ["title", "name", "label"].lazy.compactMap({ object[$0]?.stringValue }).first(where: { !$0.isEmpty }) {
            return title
        }
        return url.absoluteString
    }
}

/// 版本歷史時間軸：誰在什麼時候保存了哪一版。點一下切換到那一版（唯讀）。
struct RevisionTimeline: View {
    let detail: WorkspaceDetail
    let shownRevision: Int?
    let isTruncated: Bool
    let select: (Int) -> Void

    var body: some View {
        let lineage = CheckpointLineage(workspaceVersions: detail.versions)
        let versions = Dictionary(detail.versions.map { ($0.revision, $0) }, uniquingKeysWith: { first, _ in first })
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("版本歷史", systemImage: "clock.arrow.circlepath") {
                Text("\(detail.versions.count) 版")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lineage.entries.enumerated()), id: \.element.id) { index, entry in
                    if let version = versions[entry.revision] {
                        Button {
                            select(version.revision)
                        } label: {
                            TimelineRow(
                                version: version,
                                entry: entry,
                                laneCount: lineage.laneCount,
                                isShown: version.revision == shownRevision,
                                isLatest: index == 0,
                                isLast: index == lineage.entries.count - 1
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(version.revision == shownRevision ? .isSelected : [])
                        .accessibilityIdentifier("revisionRow-\(version.revision)")
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                if lineage.hasBranches {
                    Label("有版本不是接在最新版的路線上（分支）。分支只依伺服器記錄的「接續哪一版」畫出。", systemImage: "arrow.triangle.branch")
                        .accessibilityIdentifier("revisionBranchNote")
                } else if !lineage.hasExplicitParents, detail.versions.count > 1 {
                    Label("伺服器沒有記錄各版接續哪一版，所以照版本號排成一條線。", systemImage: "info.circle")
                }
                if isTruncated {
                    Label("只列出最近 \(detail.versions.count) 個版本。", systemImage: "ellipsis")
                }
                Label("工作區版本只能查看與比較；伺服器沒有提供還原版本的功能。", systemImage: "lock")
                    .accessibilityIdentifier("revisionReadOnlyNote")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .hubCard()
    }
}

private struct TimelineRow: View {
    let version: VersionSummary
    let entry: CheckpointLineage.Entry
    let laneCount: Int
    let isShown: Bool
    let isLatest: Bool
    let isLast: Bool

    static let laneWidth: CGFloat = 14
    static let dotY: CGFloat = 11

    private var graphWidth: CGFloat { max(1, CGFloat(laneCount)) * Self.laneWidth }

    var body: some View {
        HStack(alignment: .top, spacing: HubSpacing.s) {
            Color.clear
                .frame(width: graphWidth)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HubFlowLayout(spacing: 6) {
                    Text("第 \(version.revision) 版")
                        .font(.subheadline.weight(.semibold))
                    if isLatest {
                        HubBadge(text: "最新")
                    }
                    if isShown {
                        HubBadge(text: "正在看", systemImage: "eye", tint: .accentColor)
                    }
                    if !entry.isOnHeadPath {
                        HubBadge(text: "分支", systemImage: "arrow.triangle.branch", tint: .orange)
                    }
                    if entry.isBranchPoint {
                        HubBadge(text: "分岔點", systemImage: "arrow.triangle.split", tint: .purple)
                    }
                }
                HStack(spacing: HubSpacing.xs) {
                    HubAgentLabel(version.actor, style: .compact)
                    if let created = version.createdAt {
                        Text(HubTime.dateTime(created))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let summary = version.summary {
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                if let parent = version.parentRevision {
                    Text(entry.parentIsMissing ? "接續第 \(parent) 版（不在這份清單裡）" : "接續第 \(parent) 版")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.bottom, isLast ? 0 : HubSpacing.m)
            Spacer(minLength: 0)
        }
        .background(alignment: .leading) {
            Canvas { context, size in
                draw(in: &context, size: size)
            }
            .frame(width: graphWidth)
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(isShown ? "" : "切換到這一版")
    }

    private func x(_ lane: Int) -> CGFloat {
        CGFloat(lane) * Self.laneWidth + Self.laneWidth / 2
    }

    static func color(lane: Int) -> Color {
        lane == 0 ? Color(uiColor: .systemGray3) : MemoryPalette.color(lane)
    }

    /// 像 git log --graph：上方進來的線、往下延續的線、匯進這一版的分支線，最後畫點。
    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let dot = CGPoint(x: x(entry.lane), y: Self.dotY)
        let style = StrokeStyle(lineWidth: 2, lineCap: .round)
        for lane in entry.lanesAbove {
            var path = Path()
            if lane == entry.lane {
                path.move(to: CGPoint(x: x(lane), y: 0))
                path.addLine(to: dot)
            } else if entry.joiningLanes.contains(lane) {
                path.move(to: CGPoint(x: x(lane), y: 0))
                path.addQuadCurve(to: dot, control: CGPoint(x: x(lane), y: dot.y))
            } else {
                path.move(to: CGPoint(x: x(lane), y: 0))
                path.addLine(to: CGPoint(x: x(lane), y: size.height))
            }
            context.stroke(path, with: .color(Self.color(lane: lane)), style: style)
        }
        if entry.lanesBelow.contains(entry.lane) {
            var path = Path()
            path.move(to: dot)
            path.addLine(to: CGPoint(x: dot.x, y: size.height))
            context.stroke(path, with: .color(Self.color(lane: entry.lane)), style: style)
        } else if entry.parentIsMissing {
            // 上一版不在清單裡：畫一小段虛線表示還有更早的版本。
            var path = Path()
            path.move(to: dot)
            path.addLine(to: CGPoint(x: dot.x, y: min(size.height, dot.y + 18)))
            context.stroke(path, with: .color(Self.color(lane: entry.lane)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 4]))
        }
        let radius: CGFloat = isShown ? 6 : 5
        let rect = CGRect(x: dot.x - radius, y: dot.y - radius, width: radius * 2, height: radius * 2)
        let fill: Color = isShown ? .accentColor : Self.color(lane: entry.lane)
        context.fill(Path(ellipseIn: rect), with: .color(fill))
        if isShown {
            context.stroke(Path(ellipseIn: rect.insetBy(dx: -2, dy: -2)), with: .color(.accentColor.opacity(0.35)), lineWidth: 2)
        }
    }
}
