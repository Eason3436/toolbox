import SwiftUI

/// 共用的解析面板：文件＋掃描動畫＋狀態文字，下方的位置留給結果。
/// 記一筆、交易詳情、帳單匯入都用這個；自己不做解析，也不寫入。
struct DocumentProcessingView<Footer: View>: View {
    let model: DocumentProcessingViewModel
    var dismissTitle: String
    /// 有值時縮圖會跟表單的附件位置做共用轉場
    var flight: DocumentFlight?
    @Binding var assets: DocumentScanAssets?
    /// 文件在面板裡的位置（座標空間 `DocumentFlight.space`）
    @Binding var documentFrame: CGRect
    var onDismiss: () -> Void
    @ViewBuilder var result: Footer

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 26) {
                Spacer(minLength: 0)
                document(in: CGSize(width: min(proxy.size.width * 0.66, 280), height: min(proxy.size.height * 0.5, 380)))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(DocumentFlight.space)) } action: { documentFrame = $0 }
                ZStack(alignment: .top) {
                    DocumentStatusView(state: model.state, text: model.statusText, errorText: model.errorText,
                                       dismissTitle: dismissTitle, onRetry: { model.retry(displayScale: displayScale) },
                                       onDismiss: onDismiss)
                        .opacity(showsResult ? 0 : 1)
                    if showsResult { result }
                }
                .frame(minHeight: 150, alignment: .top)
                .padding(.horizontal, 24)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .coordinateSpace(.named(DocumentFlight.space))
        .onChange(of: scenePhase) { _, phase in model.setAnimationPaused(phase == .background) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.source?.kind == .photo ? "照片辨識" : "檔案匯入")
    }

    private var showsResult: Bool { model.isSettled && model.outcome != nil }

    @ViewBuilder
    private func document(in bounds: CGSize) -> some View {
        if model.isSettled, let image = model.thumbnail, let flight {
            let size = ScanLayout.fit(image.size, in: bounds)
            Color.clear
                .frame(width: size.width, height: size.height)
                .matchedGeometryEffect(id: DocumentFlight.Anchor.stage, in: flight.namespace)
                .overlay {
                    DocumentThumbnailView(image: image, cornerRadius: flight.isLanding ? DocumentAttachmentRow.cornerRadius
                                          : ScanLayout(documentSize: size).cornerRadius, showsShadow: !flight.isLanding)
                        .matchedGeometryEffect(id: flight.isLanding ? DocumentFlight.Anchor.attachment : .stage,
                                               in: flight.namespace, isSource: false)
                }
        } else {
            DocumentStageView(image: model.thumbnail, bounds: bounds, motion: model.motion, clock: model.clock, assets: $assets,
                              run: model.runCount, onReady: model.startAnimation, onSettled: model.animationSettled)
        }
    }
}

/// 從解析面板飛進表單的共用轉場
struct DocumentFlight {
    enum Anchor: Hashable { case stage, attachment, amountSlot, amount }
    static let space = "documentProcessing"

    let namespace: Namespace.ID
    /// true：文件和金額正在往表單的位置移動
    var isLanding = false
}
