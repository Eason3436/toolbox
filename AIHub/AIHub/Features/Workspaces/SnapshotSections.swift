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
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSectionHeader("版本歷史", systemImage: "clock.arrow.circlepath") {
                Text("\(detail.versions.count) 版")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(detail.versions.enumerated()), id: \.element.id) { index, version in
                    Button {
                        select(version.revision)
                    } label: {
                        TimelineRow(
                            version: version,
                            isShown: version.revision == shownRevision,
                            isLatest: index == 0,
                            isLast: index == detail.versions.count - 1
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(version.revision == shownRevision ? .isSelected : [])
                }
            }
            if isTruncated {
                Text("只列出最近 \(detail.versions.count) 個版本。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .hubCard()
    }
}

private struct TimelineRow: View {
    let version: VersionSummary
    let isShown: Bool
    let isLatest: Bool
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: HubSpacing.s) {
            VStack(spacing: 0) {
                Circle()
                    .fill(isShown ? Color.accentColor : Color(uiColor: .systemGray3))
                    .frame(width: 10, height: 10)
                    .padding(.top, 6)
                if !isLast {
                    Rectangle()
                        .fill(Color(uiColor: .systemGray4))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 12)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: HubSpacing.xs) {
                    Text("第 \(version.revision) 版")
                        .font(.subheadline.weight(.semibold))
                    if isLatest {
                        HubBadge(text: "最新")
                    }
                    if isShown {
                        HubBadge(text: "正在看", systemImage: "eye", tint: .accentColor)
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
                    Text("接續第 \(parent) 版")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.bottom, isLast ? 0 : HubSpacing.m)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(isShown ? "" : "切換到這一版")
    }
}
