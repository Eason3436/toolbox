import SwiftUI

/// 卡片的底色跟著天空場景走（晴天偏藍、雨天偏灰、夜晚偏深），所以卡片看起來是天空的一部分。
/// 不用模糊材質：背景是每秒 30 張的動態場景，模糊會一直重算，耗電。改用半透明色＋細邊。
private struct SceneTintKey: EnvironmentKey {
    static let defaultValue = Color(red: 0.08, green: 0.12, blue: 0.2)
}

extension EnvironmentValues {
    var sceneTint: Color {
        get { self[SceneTintKey.self] }
        set { self[SceneTintKey.self] = newValue }
    }
}

struct AtmosCard: ViewModifier {
    @Environment(\.sceneTint) private var tint
    var padding: CGFloat = Spacing.cardPadding
    var emphasis: Color?

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                ZStack {
                    shape.fill(tint.opacity(0.42))
                    if let emphasis {
                        shape.fill(emphasis.opacity(0.16))
                    }
                    shape.strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.04)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.6)
                }
            }
            .foregroundStyle(AtmosColor.primaryText)
    }
}

extension View {
    func atmosCard(padding: CGFloat = Spacing.cardPadding, emphasis: Color? = nil) -> some View {
        modifier(AtmosCard(padding: padding, emphasis: emphasis))
    }

    /// 點了有縮放回饋的卡片按鈕。
    func cardButton(action: @escaping () -> Void) -> some View {
        Button(action: action) { self.contentShape(RoundedRectangle(cornerRadius: Radius.card)) }
            .buttonStyle(PressableStyle())
    }
}

/// 卡片標題：15 pt 半粗、次要色、前面一個符號。比 1.x 的小字大，數量也少。
struct CardHeader: View {
    var title: String
    var systemImage: String
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.footnote.weight(.semibold))
                .imageScale(.medium)
            Text(title)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing).foregroundStyle(AtmosColor.tertiaryText)
            }
        }
        .font(AtmosFont.cardTitle)
        .foregroundStyle(AtmosColor.secondaryText)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// 按下去稍微縮一點（回饋），放開彈回。可中斷的 spring。
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// 小標籤（「估計」「模型」「觀測」）。
struct SourceTag: View {
    var text: String
    var color: Color = AtmosColor.tertiaryText

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(Capsule().strokeBorder(color.opacity(0.6), lineWidth: 0.6))
    }
}
