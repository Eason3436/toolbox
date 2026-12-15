import SwiftUI
import HubKit

/// 間距基準 4／8／12／16／24 pt（規格書 §4.1）。
enum HubSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let s: CGFloat = 12
    static let m: CGFloat = 16
    static let l: CGFloat = 24
}

/// 圓角：卡片一致、內層元件小一階（同心）。
enum HubRadius {
    static let card: CGFloat = 22
    static let inner: CGFloat = 14
    static let chip: CGFloat = 8
}

extension Color {
    /// 頁面底色（系統語意色，深淺色自動）。
    static let hubBackground = Color(uiColor: .systemGroupedBackground)
    /// 資料卡片：不透明、低干擾。玻璃只用在導覽、工具列與浮動控制。
    static let hubCard = Color(uiColor: .secondarySystemGroupedBackground)
    static let hubInset = Color(uiColor: .tertiarySystemGroupedBackground)
    static let hubSeparator = Color(uiColor: .separator)
}

/// 狀態色永遠搭配文字或圖示，不單靠顏色表達。
extension TaskStatus {
    var tint: Color {
        switch kind {
        case .pending: return .secondary
        case .claimed: return .blue
        case .inProgress: return .accentColor
        case .waiting: return .orange
        case .blocked: return .brown
        case .handedOff: return .purple
        case .completed: return .green
        case .failed: return .red
        case .cancelled: return .gray
        case .unknown: return .secondary
        }
    }

    /// 比例條用的實色（.secondary 不能當填色）。
    var fill: Color {
        switch kind {
        case .pending: return Color(uiColor: .systemGray3)
        case .unknown: return Color(uiColor: .systemGray4)
        case .cancelled: return Color(uiColor: .systemGray2)
        default: return tint
        }
    }
}

extension AgentIdentity {
    var tint: Color {
        switch kind {
        case .dot: return .teal
        case .claude: return .orange
        case .chatgpt: return .green
        case .codex: return .indigo
        case .gemini: return .blue
        case .antigravity: return .indigo
        case .muse: return .blue
        case .cue: return .cyan
        case .user: return .gray
        case .unknown: return .secondary
        }
    }

    /// 有官方標誌的 Agent 用 Asset 裡的原色圖片（其他用 SF Symbol）。來源與授權條件見 `AIHub/README.md`「Agent 標誌」。
    /// Claude Chat／Claude Code／Duet 都是 Claude 的標誌；ChatGPT 官方沒有自己的標誌，用的是 OpenAI 的 Blossom（深淺色兩版）。
    /// Dot 沿用原本的圖示；Muse 是 Meta 的個人 AI 助理（使用者 2026-12-15 確認），用它的「M」。
    var markAsset: String? {
        switch kind {
        case .claude: return "ClaudeMark"
        case .chatgpt: return "ChatGPTMark"
        case .codex: return "CodexMark"
        case .gemini: return "GeminiMark"
        case .antigravity: return "AntigravityMark"
        case .cue: return "CueMark"
        case .muse: return "MuseMark"
        case .dot, .user, .unknown: return nil
        }
    }

    /// 標誌在外框裡的留白比例（各家原圖的留白不同，調成看起來一樣大；不改圖本身）。
    var markInset: CGFloat {
        switch kind {
        case .codex: return 0 // 官方 App 圖示本身就是一個方塊
        case .antigravity: return 0.06
        case .cue: return 0.12
        default: return 0.17
        }
    }

    /// 標誌底下的方塊：中性色（深淺色自動），不給標誌換顏色。Codex 的 App 圖示自己有底。
    var markBackground: Color {
        kind == .codex ? .clear : .hubInset
    }

    var systemImage: String {
        switch kind {
        case .dot: return "circle.circle"
        case .claude: return "asterisk"
        case .chatgpt: return "bubble.left.and.bubble.right"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .gemini: return "diamond"
        case .antigravity: return "arrow.up.forward.circle"
        case .muse: return "paintpalette"
        case .cue: return "text.quote"
        case .user: return "person.crop.circle"
        case .unknown: return "questionmark.circle"
        }
    }
}

extension MemoryVisibility {
    var tint: Color {
        switch self {
        case .shared: return .blue
        case .personal: return .teal
        case .private: return .purple
        case .other: return .secondary
        }
    }
}

/// 記憶圖譜的分類配色（依分類在圖上的排序取色，深淺色都清楚）。
enum MemoryPalette {
    static let colors: [Color] = [.blue, .orange, .green, .pink, .purple, .teal, .indigo, .brown, .mint, .cyan, .red, .yellow]

    static func color(_ index: Int?) -> Color {
        guard let index, index >= 0 else { return .gray }
        return colors[index % colors.count]
    }
}

extension View {
    /// 不透明的資料卡片。
    func hubCard(padding: CGFloat = HubSpacing.m) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.hubCard, in: RoundedRectangle(cornerRadius: HubRadius.card, style: .continuous))
    }

    /// 依「減少動態效果」決定要不要動畫。
    func hubAnimation<V: Equatable>(_ animation: Animation? = .snappy, value: V) -> some View {
        modifier(ReduceMotionAnimation(animation: animation, value: value))
    }
}

private struct ReduceMotionAnimation<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation?
    let value: V

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

/// 卡片標題列。
struct HubSectionHeader<Trailing: View>: View {
    let title: String
    let systemImage: String?
    @ViewBuilder var trailing: Trailing

    init(_ title: String, systemImage: String? = nil, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.systemImage = systemImage
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            if let systemImage {
                Label(title, systemImage: systemImage)
                    .labelStyle(.titleAndIcon)
            } else {
                Text(title)
            }
            Spacer(minLength: HubSpacing.xs)
            trailing
        }
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
    }
}
