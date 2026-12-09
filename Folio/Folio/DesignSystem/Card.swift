import SwiftUI
import UIKit

/// 卡片底色。首頁、清單這類灰底畫面用 grouped；筆記這類白底畫面用 plain，兩種在淺色、深色都分得出層次
enum CardSurface {
    case grouped
    case plain

    var color: Color {
        switch self {
        case .grouped: Color(uiColor: .secondarySystemGroupedBackground)
        case .plain: Color(uiColor: .secondarySystemBackground)
        }
    }
}

extension View {
    /// 全 App 統一的卡片：同樣的圓角、內距、底色
    func card(_ surface: CardSurface = .grouped, padding: CGFloat = Metrics.cardPadding) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(surface.color, in: .rect(cornerRadius: Metrics.cardCorner, style: .continuous))
    }

    /// 灰底畫面（首頁、搜尋）用的背景
    func groupedBackground() -> some View {
        background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }
}

/// 卡片的標題列：圖示＋標題，右邊可以放一個動作
struct CardHeader<Trailing: View>: View {
    let title: String
    let systemImage: String?
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, systemImage: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.systemImage = systemImage
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing()
                .font(.subheadline)
        }
    }
}

/// 卡片裡的分隔線，對齊文字開頭
struct CardDivider: View {
    var leading: CGFloat = 0
    var body: some View {
        Divider().padding(.leading, leading)
    }
}
