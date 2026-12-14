import SwiftUI
import HubKit

/// 記憶分頁的三種瀏覽方式（預設 Graph）。
enum MemoryBrowseMode: String, CaseIterable, Identifiable {
    case graph, library, timeline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .graph: return "Graph"
        case .library: return "Library"
        case .timeline: return "Timeline"
        }
    }

    var accessibilityName: String {
        switch self {
        case .graph: return "關聯圖"
        case .library: return "記憶庫"
        case .timeline: return "時間軸"
        }
    }
}

/// 分享範圍標籤（圖示＋文字，顏色只是輔助）。
struct MemoryVisibilityBadge: View {
    let visibility: MemoryVisibility?

    var body: some View {
        HubBadge(
            text: visibility?.label ?? "範圍未標示",
            systemImage: visibility?.systemImage ?? "questionmark.circle",
            tint: visibility?.tint ?? .secondary
        )
        .accessibilityLabel("分享範圍：\(visibility?.label ?? "未標示")")
    }
}

/// 來源分類標籤。
struct MemoryScopeBadge: View {
    let title: String
    var color: Color?

    var body: some View {
        HStack(spacing: 4) {
            if let color {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "folder")
                    .accessibilityHidden(true)
            }
            Text(title)
                .lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, HubSpacing.xs)
        .padding(.vertical, 3)
        .background(Color.hubInset, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("分類：\(title)")
    }
}

/// 列表上的一筆記憶。
struct MemoryRow: View {
    let memory: MemoryRecord
    var scopeTitle: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: HubSpacing.xs) {
                Text(memory.displayTitle)
                    .font(.body.weight(.medium))
                    .foregroundStyle(memory.archived ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let updated = memory.updatedAt {
                    Text(HubTime.relative(updated))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let preview = memory.previewText {
                Text(preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 6))
            layout {
                MemoryVisibilityBadge(visibility: memory.visibility)
                if let scopeTitle {
                    MemoryScopeBadge(title: scopeTitle)
                }
                if memory.archived {
                    HubBadge(text: "已封存", systemImage: "archivebox", tint: .orange)
                }
                if let source = memory.source {
                    HubBadge(text: source.isNotion ? "Notion" : source.label, systemImage: source.isNotion ? "doc.text" : "link")
                }
                if let revision = memory.revision {
                    HubBadge(text: "第 \(revision) 版", systemImage: "clock.arrow.circlepath")
                }
            }
            if !memory.tagList.isEmpty {
                Text(memory.tagList.prefix(4).map { "#\($0)" }.joined(separator: " "))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("memoryRow")
    }
}

/// 標籤列（可換行）。
struct MemoryTagList: View {
    let tags: [String]

    var body: some View {
        HubFlowLayout(spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                Text("#\(tag)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, HubSpacing.xs)
                    .padding(.vertical, 3)
                    .background(Color.hubInset, in: Capsule())
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("搜尋標籤：\(tags.joined(separator: "、"))")
    }
}

/// 列表／時間軸共用的篩選條件與分類名稱。
extension Array where Element == MemoryScopeGroup {
    func title(for scope: String?) -> String? {
        guard let scope, !scope.isEmpty else { return nil }
        return first { $0.scope == scope }?.displayTitle ?? scope
    }
}

/// 記憶的「版本」說明列。
struct MemoryVersionLine: View {
    let summary: MemoryVersionSummary
    let isCurrent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: HubSpacing.xs) {
                Text("第 \(summary.revision) 版")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                if isCurrent {
                    HubBadge(text: "目前版本", systemImage: "checkmark", tint: .green)
                }
                Spacer(minLength: 0)
                if let created = summary.createdAt {
                    Text(HubTime.dateTime(created))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("沒有時間紀錄")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: HubSpacing.xs) {
                if let actor = summary.actor {
                    HubAgentLabel(actor, style: .compact)
                }
                if let action = summary.action {
                    Text(Self.actionLabel(action))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let restored = summary.restoredFrom {
                    Text("從第 \(restored) 版還原")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let text = summary.summary ?? summary.title {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func actionLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "create", "created", "insert": return "建立"
        case "update", "updated", "edit": return "修改"
        case "restore", "restored": return "還原"
        case "archive", "archived": return "封存"
        case "unarchive", "unarchived": return "解除封存"
        case "import", "imported": return "匯入"
        default: return raw
        }
    }
}
