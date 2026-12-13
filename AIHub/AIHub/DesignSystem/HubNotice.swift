import SwiftUI
import HubKit

/// 寫入後的提示（成功、衝突、失敗），放在畫面底部的玻璃卡片上：
/// 就在剛才按鍵的地方，不用捲回最上面找。
struct HubNotice: Equatable, Identifiable {
    enum Tone: Equatable { case success, warning, failure }

    var id = UUID()
    var tone: Tone
    var title: String
    var message: String
    var serverMessage: String?

    var systemImage: String {
        switch tone {
        case .success: return "checkmark.circle.fill"
        case .warning: return "arrow.triangle.2.circlepath"
        case .failure: return "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch tone {
        case .success: return .green
        case .warning: return .orange
        case .failure: return .red
        }
    }

    /// 依寫入結果組出提示。`subject` 例如「記憶」「任務」。
    static func from(
        _ outcome: HubWriteOutcome,
        success: String,
        successMessage: String,
        subject: String
    ) -> HubNotice? {
        switch outcome {
        case .saved:
            return HubNotice(tone: .success, title: success, message: successMessage)
        case .conflict(let error):
            return HubNotice(
                tone: .warning,
                title: "\(subject)已在其他地方更新",
                message: "你的變更沒有送出，也沒有覆蓋任何內容。已重新讀取伺服器上的最新版本，請確認後再操作一次。",
                serverMessage: error.presentation.serverMessage
            )
        case .failed(let error, let uncertain):
            if uncertain {
                return HubNotice(
                    tone: .warning,
                    title: "無法確定有沒有完成",
                    message: "\(error.presentation.title)。變更可能已經套用，也可能沒有；App 沒有自動重送，已重新讀取，請以畫面上的最新狀態為準。",
                    serverMessage: error.presentation.serverMessage
                )
            }
            return HubNotice(
                tone: .failure,
                title: error.presentation.title,
                message: error.presentation.message + " 變更沒有套用。",
                serverMessage: error.presentation.serverMessage
            )
        case .abandoned:
            return nil
        }
    }

    var feedback: SensoryFeedback {
        switch tone {
        case .success: return .success
        case .warning: return .warning
        case .failure: return .error
        }
    }
}

struct HubNoticeCard: View {
    let notice: HubNotice
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: HubSpacing.s) {
            Image(systemName: notice.systemImage)
                .font(.title3)
                .foregroundStyle(notice.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(notice.title)
                    .font(.subheadline.weight(.semibold))
                Text(notice.message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let serverMessage = notice.serverMessage {
                    Text("伺服器訊息：\(serverMessage)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("關閉提示")
        }
        .padding(HubSpacing.s)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: HubRadius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hubNotice")
    }
}

extension View {
    /// 底部的提示卡片＋觸覺回饋。
    func hubNotice(_ notice: Binding<HubNotice?>) -> some View {
        modifier(HubNoticeModifier(notice: notice))
    }
}

private struct HubNoticeModifier: ViewModifier {
    @Binding var notice: HubNotice?

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                if let current = notice {
                    HubNoticeCard(notice: current) { notice = nil }
                        .padding(.horizontal, HubSpacing.m)
                        .padding(.bottom, HubSpacing.xs)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .hubAnimation(value: notice)
            .sensoryFeedback(trigger: notice) { _, new in
                new?.feedback
            }
    }
}

/// 從篩選選單選一個值的小工具：Optional 選項（nil＝全部）。
struct HubFilterPicker<Value: Hashable>: View {
    let title: String
    let systemImage: String
    let allLabel: String
    let options: [(value: Value, label: String)]
    @Binding var selection: Value?

    var body: some View {
        Picker(selection: $selection) {
            Text(allLabel).tag(Value?.none)
            ForEach(options, id: \.value) { option in
                Text(option.label).tag(Value?.some(option.value))
            }
        } label: {
            Label(title, systemImage: systemImage)
        }
        .pickerStyle(.menu)
    }
}
