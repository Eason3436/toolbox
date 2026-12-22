import SwiftUI

/// 記憶列表多選時的底部操作列。
struct MemorySelectionBar: View {
    let count: Int
    let cancel: () -> Void
    let move: () -> Void

    var body: some View {
        HStack(spacing: HubSpacing.s) {
            Button("取消", action: cancel)
                .buttonStyle(.glass)
            Button(action: move) {
                Text(count == 0 ? "請選取記憶" : "移動 \(count.formatted()) 筆")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .disabled(count == 0)
            .accessibilityIdentifier("moveSelectedButton")
        }
        .controlSize(.large)
        .padding(.horizontal, HubSpacing.m)
        .padding(.bottom, HubSpacing.xs)
    }
}
