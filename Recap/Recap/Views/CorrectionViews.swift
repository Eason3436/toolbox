import SwiftUI

/// 逐字稿上方的 Claude 校正狀態：未校正／等待／校正中（可取消）／已校正／原文已更新／失敗（可重試）。
struct CorrectionStatusRow: View {
    let id: UUID
    let info: CorrectionInfo?
    /// 校正版跟目前原文對得上
    let isCurrent: Bool
    let hasText: Bool
    /// 有逐行校正結果可以看
    let hasCorrected: Bool
    var onStart: () -> Void

    @Environment(ProcessingQueue.self) private var queue

    var body: some View {
        if queue.activeCorrection == id {
            HStack(spacing: 10) {
                ThinkingIndicator(activity: .working)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Claude 校正中…").font(.footnote)
                    if let progress = queue.correctionProgress, progress.total > 0 {
                        ProgressView(value: Double(progress.done), total: Double(progress.total))
                            .accessibilityValue("\(progress.done)／\(progress.total) 批")
                    }
                }
                Spacer(minLength: 8)
                Button("取消") { cancel() }.font(.footnote)
            }
            .foregroundStyle(.secondary)
        } else if let info {
            switch info.state {
            case .queued:
                HStack {
                    Label("等待 Claude 校正", systemImage: "clock").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("取消") { cancel() }.font(.footnote)
                }
            case .failed:
                VStack(alignment: .leading, spacing: 6) {
                    Label("校正失敗：\(info.error ?? "未知原因")", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                    if hasCorrected {
                        Text("目前顯示上一次的校正版。").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("重試", systemImage: "arrow.clockwise", action: onStart)
                        .buttonStyle(.glass).font(.footnote)
                }
            case .done:
                if isCurrent {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(doneText(info), systemImage: "checkmark.seal").font(.footnote).foregroundStyle(.secondary)
                        if let count = info.reviewIDs?.count, count > 0 {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                ReviewMark()
                                Text("的句子有聽不清的重要詞（術語、數字、人名等），那幾個字保留原始辨識，點問號看說明。")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if info.usesOldRules {
                            HStack {
                                Text("校正規則更新了：全形標點、清掉口頭禪和雜訊").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("重新校正", action: onStart).font(.footnote)
                            }
                        }
                    }
                } else {
                    HStack {
                        Label("原文已更新，校正版不適用", systemImage: "arrow.triangle.2.circlepath")
                            .font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button("重新校正", action: onStart).font(.footnote)
                    }
                }
            }
        } else if AIConfig.usesClaude, hasText {
            HStack {
                Label("未校正", systemImage: "text.badge.checkmark").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button("AI 校正", action: onStart).font(.footnote)
            }
        }
    }

    private func doneText(_ info: CorrectionInfo) -> String {
        var text = "已用 Claude 校正"
        if let date = info.correctedAt { text += "・\(date.formatted(date: .abbreviated, time: .shortened))" }
        if let count = info.reviewIDs?.count, count > 0 { text += "・\(count) 句待核對" }
        return text
    }

    private func cancel() {
        Haptics.soft()
        queue.cancelCorrection(id)
    }
}

/// 待核對的句子：旁邊一個小問號，點了說明是什麼意思。
struct ReviewMark: View {
    @State private var showing = false

    static let explanation = "Claude 不確定這句裡的重要詞（像術語、數字、人名、作業或考試的資訊），所以那幾個字保留原始辨識，句子其他部分已經校正。可以聽錄音確認；切到「原文」看原始辨識。"

    var body: some View {
        Button {
            Haptics.tap()
            showing = true
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.caption)
                .foregroundStyle(.orange)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("待核對")
        .accessibilityHint("說明這個標記")
        .popover(isPresented: $showing) {
            Text(Self.explanation)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 260, alignment: .leading)
                .padding()
                .presentationCompactAdaptation(.popover)
        }
    }
}

extension View {
    /// 第一次要把逐字稿送到 Claude 前問一次。同意才執行 onAccept；不要就把自動校正關掉。
    func correctionConsent(isPresented: Binding<Bool>, onAccept: @escaping () -> Void) -> some View {
        modifier(CorrectionConsentAlert(isPresented: isPresented, onAccept: onAccept))
    }
}

private struct CorrectionConsentAlert: ViewModifier {
    @Binding var isPresented: Bool
    var onAccept: () -> Void
    @Environment(AppSettings.self) private var settings

    func body(content: Content) -> some View {
        content.alert("用 Claude 校正逐字稿？", isPresented: $isPresented) {
            Button("校正") {
                CorrectionConsent.answer = true
                onAccept()
            }
            Button("不要", role: .cancel) {
                CorrectionConsent.answer = false
                settings.aiCorrection = false
            }
        } message: {
            Text(CorrectionConsent.message)
        }
    }
}

/// 手動按「AI 校正」：沒同意過先問。
@MainActor
enum CorrectionRequest {
    static func start(asking ask: Binding<Bool>, run: () -> Void) {
        if CorrectionConsent.accepted {
            Haptics.tap()
            run()
        } else {
            ask.wrappedValue = true
        }
    }
}
