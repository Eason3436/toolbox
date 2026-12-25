import SwiftUI

/// 辨識結果從文件上的原本位置浮出來：金額最大，商家、日期在下面。
/// OCR 沒有給可靠位置的欄位改用淡入和小位移。
struct ExtractionTransitionView: View {
    let draft: EntryDraft
    let currency: String
    let documentFrame: CGRect
    var flight: DocumentFlight?
    /// 欄位都到位了
    var onExtracted: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isLifted = false

    /// 金額在面板上是表單大小的 0.72 倍，飛過去時放大到 1
    private static let restingScale = 0.72

    private var isLanding: Bool { flight?.isLanding ?? false }

    var body: some View {
        VStack(spacing: 6) {
            amount
            if !draft.merchant.isEmpty {
                Text(draft.merchant)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .modifier(LiftModifier(region: region(.merchant), isLifted: isLifted))
                    .opacity(isLanding ? 0 : 1)
            }
            if let date = draft.date {
                Text(DateText.localized(date, "yMMMd"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .modifier(LiftModifier(region: region(.date), isLifted: isLifted))
                    .opacity(isLanding ? 0 : 1)
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear(perform: lift)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var amount: some View {
        let text = Text(AmountDisplay.format(AmountInputLogic(text: Money.plain(draft.amount, currency: currency)), currencyCode: currency))
            .font(.system(size: 64, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .scaleEffect(isLanding ? 1 : Self.restingScale)
        if let flight {
            Color.clear
                .frame(height: 56)
                .matchedGeometryEffect(id: DocumentFlight.Anchor.amountSlot, in: flight.namespace)
                .overlay {
                    text
                        .matchedGeometryEffect(id: flight.isLanding ? DocumentFlight.Anchor.amount : .amountSlot, in: flight.namespace,
                                               properties: .position, isSource: false)
                        .modifier(LiftModifier(region: region(.amount), isLifted: isLifted))
                }
        } else {
            text
                .frame(height: 56)
                .modifier(LiftModifier(region: region(.amount), isLifted: isLifted))
        }
    }

    private func region(_ field: EntryDraft.Field) -> CGRect? {
        guard !reduceMotion, documentFrame.width > 0, let r = draft.regions[field] else { return nil }
        return CGRect(x: documentFrame.minX + r.minX * documentFrame.width, y: documentFrame.minY + r.minY * documentFrame.height,
                      width: r.width * documentFrame.width, height: r.height * documentFrame.height)
    }

    private func lift() {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.62, dampingFraction: 0.86)) {
            isLifted = true
        } completion: {
            onExtracted()
        }
    }
}

/// 從 `region`（面板座標）移到自己的位置；沒有 region 就從下方淡入
private struct LiftModifier: ViewModifier {
    let region: CGRect?
    let isLifted: Bool

    func body(content: Content) -> some View {
        content
            .visualEffect { [region, isLifted] effect, proxy in
                let frame = proxy.frame(in: .named(DocumentFlight.space))
                let start = region ?? CGRect(x: frame.minX, y: frame.minY + 14, width: frame.width, height: frame.height)
                let scale = region == nil ? 1 : min(max(start.height / max(frame.height, 1), 0.12), 1)
                return effect
                    .scaleEffect(isLifted ? 1 : scale)
                    .offset(x: isLifted ? 0 : start.midX - frame.midX, y: isLifted ? 0 : start.midY - frame.midY)
            }
            .opacity(isLifted ? 1 : 0)
    }
}
