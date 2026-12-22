import SwiftUI
import HubKit

/// 權限與分類的異動紀錄（伺服器只記 ID 與設定值，不含記憶標題或正文）。
struct MemoryAccessAuditView: View {
    let state: MemoryAccessState

    var body: some View {
        List {
            Section {
                ForEach(state.audit) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title(entry))
                            .font(.body.weight(.medium))
                        Text(detail(entry))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        HubTimestampText(entry.at)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("memoryAccessAuditRow")
                }
            } footer: {
                Text("只有你登入 App 才能變更這些設定。最多顯示最近 100 筆。")
            }
        }
        .overlay {
            if state.audit.isEmpty {
                HubEmptyState(title: "沒有異動紀錄", systemImage: "clock.arrow.circlepath", message: "變更權限、移動記憶或新增記憶庫之後會記在這裡。")
            }
        }
    }

    private func title(_ entry: MemoryAccessAuditEntry) -> String {
        switch entry.action {
        case "access_change": return "變更權限"
        case "memory_move": return "移動記憶"
        case "library_create": return "新增記憶庫"
        case "library_rename": return "重新命名記憶庫"
        case "activate": return "啟用權限限制"
        default: return entry.action
        }
    }

    private func detail(_ entry: MemoryAccessAuditEntry) -> String {
        switch entry.action {
        case "access_change":
            let agent = entry.agentID.map { AgentIdentity($0).detailedName } ?? "未知 AI"
            return "\(agent)・\(library(entry.libraryID))：\(level(entry.before)) → \(level(entry.after))"
        case "memory_move":
            return "1 筆：\(library(entry.before)) → \(library(entry.after))"
        case "library_create":
            return entry.after ?? ""
        case "library_rename":
            return "\(entry.before ?? "") → \(entry.after ?? "")"
        case "activate":
            return "伺服器開始檢查每一次記憶存取"
        default:
            return [entry.before, entry.after].compactMap(\.self).joined(separator: " → ")
        }
    }

    private func library(_ id: String?) -> String {
        state.library(id: id)?.name ?? "未知記憶庫"
    }

    private func level(_ raw: String?) -> String {
        raw.map { MemoryAccessLevel(rawValue: $0)?.label ?? $0 } ?? "未知"
    }
}
