import SwiftUI
import SwiftData

/// 一輪背完：這輪的字和評分、下次什麼時候出現；清單的一輪可以接著「再 3 個」或「背完剩下的」
struct RoundSummaryView: View {
    struct Result: Identifiable {
        let card: Card
        let rating: Rating
        var id: String { card.id }
    }

    let results: [Result]
    /// 清單的一輪（考前清單、自主單字書）才能接著背
    let isList: Bool
    /// 同一區還剩幾個字
    let remaining: Int
    let batch: StudyBatch
    let onMore: (StudyBatch) -> Void
    let onClose: () -> Void

    @State private var appeared = false

    /// 「再 3 個」：剛剛是幾個就再幾個，專注背完的話給 5 個
    private var quick: Int { batch.limit ?? 5 }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                header
                if !results.isEmpty {
                    list
                }
            }
            .padding(.top, 24)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            actions
                .padding(.top, 8)
        }
        .onAppear {
            withAnimation(.spring(duration: 0.5, bounce: 0.25)) { appeared = true }
        }
        .sensoryFeedback(.success, trigger: appeared) { _, new in new }
    }

    private var header: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .stroke(Color.er.outline, lineWidth: 10)
                Circle()
                    .trim(from: 0, to: appeared ? 1 : 0)
                    .stroke(Color.er.ratingGood, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: "checkmark")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(Color.er.ratingGood)
                    .scaleEffect(appeared ? 1 : 0.6)
                    .opacity(appeared ? 1 : 0)
            }
            .frame(width: 112, height: 112)
            .accessibilityHidden(true)

            Text(results.isEmpty ? "這一輪結束了" : "\(results.count.formatted()) 個字背好了")
                .font(.title2.weight(.bold))
                .foregroundStyle(Color.er.text)
            if isList {
                Text(remaining > 0 ? "這一區還有 \(remaining.formatted()) 個" : "這一區今天背完了")
                    .font(.subheadline)
                    .foregroundStyle(Color.er.textSecondary)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(results) { result in
                HStack(spacing: Theme.Spacing.row) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.card.word)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.er.text)
                            .lineLimit(1)
                        Text(result.card.zh)
                            .font(.caption)
                            .foregroundStyle(Color.er.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(result.rating.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(result.rating.color)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(result.rating.color.opacity(0.12), in: Capsule())
                    Text(nextText(result.card))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(Color.er.textSecondary)
                        .frame(minWidth: 56, alignment: .trailing)
                }
                .padding(.horizontal, Theme.Spacing.card)
                .padding(.vertical, 11)
                .accessibilityElement(children: .combine)
                if result.id != results.last?.id {
                    Divider().overlay(Color.er.outline).padding(.leading, Theme.Spacing.card)
                }
            }
        }
        .erCard(padding: 0)
    }

    /// 下次出現：今天之內就說「今天再出」，其他說幾天後
    private func nextText(_ card: Card) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: card.due)).day ?? 0
        switch days {
        case ..<1: return "今天再出"
        case 1: return "明天"
        default: return "\(days.formatted()) 天後"
        }
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 10) {
            if isList && remaining > 0 {
                Button {
                    onMore(.quick(quick))
                } label: {
                    Text("再 \(min(quick, remaining).formatted()) 個")
                        .font(.headline)
                        .foregroundStyle(Color.er.onPrimary)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(Color.er.primary)
                HStack(spacing: 10) {
                    if remaining > quick {
                        Button {
                            onMore(.focus)
                        } label: {
                            Text("背完剩下 \(remaining.formatted()) 個")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(Color.er.text)
                    }
                    Button(action: onClose) {
                        Text("先到這裡")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.er.textSecondary)
                }
            } else {
                Button(action: onClose) {
                    Text("完成")
                        .font(.headline)
                        .foregroundStyle(Color.er.onPrimary)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(Color.er.primary)
            }
        }
    }
}

/// 清單一輪的進度：每個字一格（字太多就變成一條）
struct RoundProgressBar: View {
    let total: Int
    let done: Int

    var body: some View {
        Group {
            if total > 0 && total <= 20 {
                HStack(spacing: 3) {
                    ForEach(0..<total, id: \.self) { position in
                        Capsule()
                            .fill(position < done ? Color.er.text : (position == done ? Color.er.mid : Color.er.outline))
                    }
                }
            } else {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.er.outline)
                        Capsule()
                            .fill(Color.er.text)
                            .frame(width: total == 0 ? 0 : proxy.size.width * CGFloat(done) / CGFloat(total))
                    }
                }
            }
        }
        .frame(height: 4)
        .animation(RatingBar.morph, value: done)
        .accessibilityHidden(true)
    }
}

#Preview("淺色") {
    let container = PreviewData.container
    let cards = ((try? container.mainContext.fetch(FetchDescriptor<Card>())) ?? []).prefix(3)
    RoundSummaryView(
        results: zip(cards, [Rating.good, .again, .easy]).map { RoundSummaryView.Result(card: $0, rating: $1) },
        isList: true, remaining: 8, batch: .quick(3), onMore: { _ in }, onClose: {}
    )
    .padding(.horizontal, Theme.Spacing.page)
    .erPageBackground()
    .modelContainer(container)
}

#Preview("深色") {
    let container = PreviewData.container
    let cards = ((try? container.mainContext.fetch(FetchDescriptor<Card>())) ?? []).prefix(3)
    RoundSummaryView(
        results: zip(cards, [Rating.good, .hard, .easy]).map { RoundSummaryView.Result(card: $0, rating: $1) },
        isList: false, remaining: 0, batch: .focus, onMore: { _ in }, onClose: {}
    )
    .padding(.horizontal, Theme.Spacing.page)
    .erPageBackground()
    .modelContainer(container)
    .preferredColorScheme(.dark)
}
