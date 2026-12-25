import SwiftUI

/// 文件下方的狀態文字；失敗時換成原因和重試
struct DocumentStatusView: View {
    let state: DocumentProcessingState
    let text: String
    let errorText: String?
    var dismissTitle = "手動輸入"
    var onRetry: () -> Void = {}
    var onDismiss: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 16) {
            if state == .failed {
                Text(errorText ?? "沒有辨識成功。")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Button(dismissTitle, action: onDismiss).buttonStyle(.glass)
                    Button("再試一次", action: onRetry).buttonStyle(.glassProminent)
                }
                .controlSize(.large)
            } else {
                HStack(spacing: 8) {
                    // 減少動態效果時沒有掃描動畫，用系統的轉圈表示還在跑
                    if reduceMotion, state.isProcessing { ProgressView().controlSize(.small) }
                    Text(text)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .frame(maxWidth: 320)
        .animation(.easeInOut(duration: 0.25), value: text)
        .onChange(of: text) { _, new in
            guard !new.isEmpty else { return }
            AccessibilityNotification.Announcement(state == .failed ? (errorText ?? new) : new).post()
        }
    }
}
