import SwiftUI

/// 讀取中的骨架：照真正版面的形狀排列，只有灰色色塊，沒有任何文字或數字（不是假資料）。
/// 一道光從 leading 掃到 trailing，表示正在連線；開「減少動態效果」時靜止。

extension Color {
    /// 骨架色塊（半透明系統填色，深淺色自動）。
    static let hubSkeleton = Color(uiColor: .systemFill)
}

/// 一塊骨架。`width` 為 nil 時撐滿可用寬度。
struct HubSkeletonBlock: View {
    var width: CGFloat?
    var height: CGFloat = 12
    var radius: CGFloat?

    var body: some View {
        RoundedRectangle(cornerRadius: radius ?? height / 2, style: .continuous)
            .fill(Color.hubSkeleton)
            .frame(width: width, height: height)
    }
}

extension View {
    /// 骨架的光澤。時間取自系統時鐘，同一頁的每一塊同步掃過；畫面消失就停。
    func hubShimmer() -> some View {
        modifier(HubShimmer())
    }

    /// 骨架對 VoiceOver 只是一句「正在讀取…」。
    func hubSkeletonAccessibility(_ label: String) -> some View {
        self
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

private struct HubShimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    /// 一次掃過的時間（秒）。
    private let period: Double = 1.4

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    TimelineView(.animation) { context in
                        let progress = context.date.timeIntervalSinceReferenceDate
                            .truncatingRemainder(dividingBy: period) / period
                        GeometryReader { proxy in
                            let band = max(96, proxy.size.width * 0.4)
                            LinearGradient(
                                colors: [.clear, highlight, .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: band, height: proxy.size.height)
                            .offset(x: -band + (proxy.size.width + band) * progress)
                        }
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }

    private var highlight: Color {
        Color.white.opacity(colorScheme == .dark ? 0.10 : 0.55)
    }
}

/// 一張卡片的骨架：標題列＋幾列「圖示＋兩行字」。
struct HubSkeletonCard: View {
    var rows: Int = 3
    var showsBar = false

    private static let primaryWidths: [CGFloat] = [176, 136, 196, 120]
    private static let secondaryWidths: [CGFloat] = [92, 112, 72, 100]

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            HubSkeletonBlock(width: 112, height: 16)
            if showsBar {
                HubSkeletonBlock(height: 10)
            }
            ForEach(0..<rows, id: \.self) { index in
                HStack(spacing: HubSpacing.s) {
                    HubSkeletonBlock(width: 22, height: 22, radius: 11)
                    VStack(alignment: .leading, spacing: 6) {
                        HubSkeletonBlock(width: Self.primaryWidths[index % 4], height: 12)
                        HubSkeletonBlock(width: Self.secondaryWidths[index % 4], height: 10)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .hubCard()
    }
}

/// 總覽：四張指標卡＋任務狀態＋近期工作。
struct OverviewSkeleton: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: HubSpacing.s), GridItem(.flexible(), spacing: HubSpacing.s)]
        VStack(alignment: .leading, spacing: HubSpacing.l) {
            LazyVGrid(columns: columns, spacing: HubSpacing.s) {
                ForEach(0..<4, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: HubSpacing.xs) {
                        HubSkeletonBlock(width: 24, height: 24, radius: 7)
                        HubSkeletonBlock(width: 64, height: 28, radius: 8)
                        HubSkeletonBlock(width: 84, height: 12)
                    }
                    .hubCard()
                }
            }
            HubSkeletonCard(rows: 3, showsBar: true)
            HubSkeletonCard(rows: 4)
        }
        .hubShimmer()
        .hubSkeletonAccessibility("正在讀取總覽")
    }
}

/// 清單（工作區、任務）的一列骨架，放在 List 裡跟真正的列同樣的樣式。
struct HubSkeletonListRow: View {
    let index: Int

    private static let titleWidths: [CGFloat] = [188, 150, 210, 132, 172, 120]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HubSkeletonBlock(width: Self.titleWidths[index % Self.titleWidths.count], height: 14)
                Spacer(minLength: HubSpacing.xs)
                HubSkeletonBlock(width: 40, height: 10)
            }
            HStack(spacing: HubSpacing.xs) {
                HubSkeletonBlock(width: 16, height: 16, radius: 8)
                HubSkeletonBlock(width: 64, height: 10)
                HubSkeletonBlock(width: 52, height: 10)
            }
            HubSkeletonBlock(width: 96, height: 10)
        }
        .padding(.vertical, 4)
        .hubShimmer()
    }
}

/// 清單的骨架區段：第一列對 VoiceOver 說「正在讀取」，其他列隱藏。
struct HubSkeletonListSection: View {
    let label: String
    var rows: Int = 6

    var body: some View {
        Section {
            ForEach(0..<rows, id: \.self) { index in
                HubSkeletonListRow(index: index)
                    .hubSkeletonAccessibility(label)
                    .accessibilityHidden(index > 0)
            }
        }
    }
}

/// 工作區詳情：標題、膠囊、草稿段落、清單。
struct WorkspaceDetailSkeleton: View {
    private static let lineWidths: [CGFloat?] = [nil, nil, 220, nil, nil, 160]

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.l) {
            VStack(alignment: .leading, spacing: HubSpacing.s) {
                HubSkeletonBlock(width: 220, height: 24, radius: 8)
                HStack(spacing: 6) {
                    HubSkeletonBlock(width: 56, height: 22)
                    HubSkeletonBlock(width: 76, height: 22)
                    HubSkeletonBlock(width: 96, height: 22)
                }
                HubSkeletonBlock(width: 168, height: 14)
            }
            VStack(alignment: .leading, spacing: 10) {
                HubSkeletonBlock(width: 88, height: 16)
                ForEach(Array(Self.lineWidths.enumerated()), id: \.offset) { _, width in
                    HubSkeletonBlock(width: width, height: 12)
                }
            }
            .hubCard()
            HubSkeletonCard(rows: 2)
        }
        .hubShimmer()
    }
}
