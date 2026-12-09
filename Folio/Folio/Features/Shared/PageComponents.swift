import SwiftData
import SwiftUI

/// 頁面圖示：Notion 的 emoji，沒有就用系統符號
struct PageIcon: View {
    let page: PageRecord
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let emoji = page.iconEmoji {
                Text(emoji).font(.system(size: size * 0.9))
            } else {
                Image(systemName: page.kind == .page ? "doc.text" : "tablecells")
                    .font(.system(size: size * 0.8))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size + 6, height: size + 6)
        .accessibilityHidden(true)
    }
}

/// 列表用的一列：圖示、標題、所在位置或時間
struct PageRow: View {
    let page: PageRecord
    var showsTime = false
    var subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            PageIcon(page: page)
            VStack(alignment: .leading, spacing: 2) {
                Text(page.displayTitle)
                    .font(.body)
                    .lineLimit(1)
                if let line = secondaryLine {
                    Text(line)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if page.isFavorite {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(.yellow)
                    .accessibilityLabel("已收藏")
            }
        }
        .padding(.vertical, 8)
        .contentShape(.rect)
    }

    private var secondaryLine: String? {
        if let subtitle { return subtitle }
        if showsTime { return page.lastEditedTime.formatted(.relative(presentation: .named)) }
        return nil
    }
}

/// 長按選單：收藏、在 Notion 開啟、分享
struct PageContextMenu: View {
    @Environment(\.modelContext) private var context
    let page: PageRecord

    var body: some View {
        Button {
            Favorites.toggle(page, context: context)
        } label: {
            Label(page.isFavorite ? "取消收藏" : "加入收藏", systemImage: page.isFavorite ? "star.slash" : "star")
        }
        if let url = page.notionURL, !page.isSample {
            Link(destination: url) { Label("在 Notion 開啟", systemImage: "arrow.up.forward.app") }
            ShareLink(item: url) { Label("分享連結", systemImage: "square.and.arrow.up") }
        }
    }
}

enum Favorites {
    @MainActor
    static func toggle(_ page: PageRecord, context: ModelContext) {
        if page.isFavorite {
            page.isFavorite = false
        } else {
            let all = (try? context.fetch(FetchDescriptor<PageRecord>(predicate: #Predicate { $0.isFavorite }))) ?? []
            page.favoriteOrder = (all.map(\.favoriteOrder).max() ?? 0) + 1
            page.isFavorite = true
        }
        try? context.save()
    }
}

/// 低干擾的同步狀態：平常只是一個小圖示，同步中轉圈，離線、失敗或有修改等著送才換圖示
struct SyncStatusView: View {
    @Environment(SyncEngine.self) private var sync
    @Environment(Outbox.self) private var outbox
    @State private var showsDetail = false
    @State private var showsChanges = false

    var body: some View {
        Button { showsDetail = true } label: {
            Group {
                if outbox.attentionCount > 0 {
                    Image(systemName: "exclamationmark.icloud").foregroundStyle(.orange)
                } else {
                    switch sync.phase {
                    case .syncing: ProgressView().controlSize(.small)
                    case .offline: Image(systemName: "icloud.slash")
                    case .failed: Image(systemName: "exclamationmark.icloud")
                    case .idle:
                        if outbox.isSending {
                            ProgressView().controlSize(.small)
                        } else if outbox.pendingCount > 0 {
                            Image(systemName: "icloud.and.arrow.up")
                        } else {
                            Image(systemName: sync.isConnected ? "checkmark.icloud" : "icloud")
                        }
                    }
                }
            }
            .foregroundStyle(.secondary)
        }
        .accessibilityLabel(label)
        .popover(isPresented: $showsDetail) {
            VStack(alignment: .leading, spacing: 6) {
                Text(label).font(.headline)
                if let last = sync.lastSyncedAt {
                    Text("上次同步：\(last.formatted(.relative(presentation: .named)))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if outbox.pendingCount > 0 {
                    Text(pendingLine)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("查看修改") {
                        showsDetail = false
                        showsChanges = true
                    }
                    .font(.footnote.weight(.medium))
                    .padding(.top, 2)
                }
            }
            .padding()
            .frame(minWidth: 220, alignment: .leading)
            .presentationCompactAdaptation(.popover)
        }
        .sheet(isPresented: $showsChanges) {
            NavigationStack { PendingChangesView() }
        }
    }

    private var pendingLine: String {
        let waiting = outbox.pendingCount - outbox.attentionCount
        var parts: [String] = []
        if waiting > 0 { parts.append("\(waiting.formatted()) 項修改等著送出") }
        if outbox.attentionCount > 0 { parts.append("\(outbox.attentionCount.formatted()) 項需要你確認") }
        return parts.joined(separator: "，")
    }

    private var label: String {
        if outbox.attentionCount > 0 { return "有修改需要你確認" }
        switch sync.phase {
        case .syncing(let text): return text
        case .offline: return outbox.pendingCount > 0 ? "離線中，修改會在連線後送出" : "離線中，顯示本機資料"
        case .failed(let message): return message
        case .idle:
            if outbox.isSending { return "正在儲存到 Notion" }
            if outbox.pendingCount > 0 { return "有修改還沒送出" }
            return sync.isConnected ? "已同步" : "尚未連接 Notion"
        }
    }
}
