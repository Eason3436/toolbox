import SwiftUI

/// App 不在前景（App 切換器、控制中心、通知中心拉下）時蓋住畫面，避免私人草稿出現在系統快照。
/// 用不透明底色，不用毛玻璃：模糊後的文字仍可能被辨識。
/// Face ID 屬本機隱私鎖，之後的階段才加，也不取代後端身分驗證。
struct PrivacyShield: View {
    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
                .ignoresSafeArea()
            VStack(spacing: HubSpacing.s) {
                HubLogoMark(size: 64)
                Text("AI Hub")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("AI Hub 內容已隱藏")
    }
}

extension View {
    /// 依 scenePhase 遮蔽敏感畫面。
    func privacyShielded() -> some View {
        modifier(PrivacyShieldModifier())
    }
}

private struct PrivacyShieldModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .overlay {
                if scenePhase != .active {
                    PrivacyShield()
                        .transition(.opacity)
                }
            }
    }
}
