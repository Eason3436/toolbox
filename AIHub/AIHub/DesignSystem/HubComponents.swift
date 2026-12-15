import SwiftUI
import HubKit

/// 總覽的指標卡。數值未知時顯示「—」，不拿陣列長度代替。
struct HubMetricCard: View {
    let title: String
    let value: Int?
    let systemImage: String
    var footnote: String?
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: HubSpacing.xs) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(value.map { $0.formatted() } ?? "—")
                .font(.system(.title, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(value ?? 0)))
                .hubAnimation(value: value)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let footnote {
                Text(footnote)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .hubCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value.map { "\($0)" } ?? "無資料")
        .accessibilityHint(footnote ?? "")
    }
}

/// Agent 標籤：品牌標誌＋名稱（顏色只是輔助）。名稱、標誌都來自 Agent Registry（`AgentIdentity`），全 App 共用。
/// 不認得的 Agent：伺服器有登記名稱就用它，否則顯示原 ID，圖示是中性的問號。
struct HubAgentLabel: View {
    enum Style { case regular, compact }

    @Environment(HubStore.self) private var hub: HubStore?
    let raw: String?
    var style: Style = .regular
    /// 顯示來源 client（例如「Claude・Claude Code」）；稽核類畫面用。
    var showsClient = false

    init(_ raw: String?, style: Style = .regular, showsClient: Bool = false) {
        self.raw = raw
        self.style = style
        self.showsClient = showsClient
    }

    private var identity: AgentIdentity {
        AgentIdentity(raw, registeredName: hub?.registeredName(for: raw))
    }

    var body: some View {
        let identity = identity
        HStack(spacing: style == .compact ? 4 : 6) {
            HubAgentMark(identity: identity, size: style == .compact ? 16 : 22)
            Text(showsClient ? identity.detailedName : identity.displayName)
                .font(style == .compact ? .caption : .subheadline)
                .foregroundStyle(identity.isKnown ? .primary : .secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(identity.isKnown ? "Agent \(identity.detailedName)" : "未知 Agent \(identity.displayName)")
    }
}

/// Agent 的標誌：有官方標誌就用 Asset 裡的原色圖（等比例、不重新著色），沒有就是 SF Symbol 加淡色圓底。
/// 外框一律是同樣大小的圓角方形，視覺尺寸一致。
struct HubAgentMark: View {
    let identity: AgentIdentity
    var size: CGFloat = 22

    var body: some View {
        Group {
            if let asset = identity.markAsset {
                Image(asset)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(size * identity.markInset)
                    .frame(width: size, height: size)
                    .background(identity.markBackground, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                            .strokeBorder(Color.hubSeparator.opacity(0.35), lineWidth: 0.5)
                    }
            } else {
                Image(systemName: identity.systemImage)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(identity.tint)
                    .frame(width: size, height: size)
                    .background(identity.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }
}

/// 任務狀態標籤（圖示＋文字＋顏色）。
struct HubStatusLabel: View {
    let status: TaskStatus

    // 用 HStack 不用 Label：Label 在 List 列裡會套列表的圖示欄，放進自訂 Layout 時文字被擠掉。
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: status.systemImage)
                .accessibilityHidden(true)
            Text(status.label)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(status.tint)
        .padding(.horizontal, HubSpacing.xs)
        .padding(.vertical, 3)
        .background(status.tint.opacity(0.12), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.isKnown ? "狀態：\(status.label)" : "未知狀態：\(status.label)")
    }
}

/// 小膠囊標籤（私人、保存模式、版本等）。
struct HubBadge: View {
    let text: String
    var systemImage: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).accessibilityHidden(true)
            }
            Text(text)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(tint)
        .padding(.horizontal, HubSpacing.xs)
        .padding(.vertical, 3)
        .background(Color.hubInset, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// 空白狀態：說清楚為什麼是空的，不放假按鈕。
struct HubEmptyState: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        }
    }
}

/// 錯誤狀態：原因＋（可以的話）重試。403 不會顯示成空資料，另外提供「重新登入」。
struct HubErrorState: View {
    let error: HubAPIError
    var retry: (() async -> Void)?
    @Environment(SessionStore.self) private var session
    @State private var isRetrying = false

    var body: some View {
        let presentation = error.presentation
        ContentUnavailableView {
            Label(presentation.title, systemImage: presentation.systemImage)
        } description: {
            VStack(spacing: HubSpacing.xs) {
                Text(presentation.message)
                if let serverMessage = presentation.serverMessage {
                    Text("伺服器訊息：\(serverMessage)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let detail = presentation.technicalDetail {
                    Text(detail)
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }
            }
        } actions: {
            if let retry, error.allowsManualRetry {
                Button {
                    Task {
                        isRetrying = true
                        await retry()
                        isRetrying = false
                    }
                } label: {
                    if isRetrying {
                        ProgressView()
                            .accessibilityLabel("正在重試")
                    } else {
                        Label("重試", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isRetrying)
                .accessibilityIdentifier("retryButton")
            }
            if error.offersSignInAgain, session.account != nil {
                Button("重新登入") {
                    Task { await session.signInAgain() }
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("signInAgainButton")
            }
        }
    }
}

/// 有資料但更新失敗或離線時的提示列：標示上次更新時間，不顯示「已同步」。
struct HubStaleBanner: View {
    let title: String
    let detail: String?
    let systemImage: String
    var retry: (() async -> Void)?
    @State private var isRetrying = false

    var body: some View {
        HStack(alignment: .top, spacing: HubSpacing.s) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if let retry {
                Button {
                    Task {
                        isRetrying = true
                        await retry()
                        isRetrying = false
                    }
                } label: {
                    if isRetrying {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("正在重試")
                    } else {
                        Text("重試")
                    }
                }
                .font(.subheadline.weight(.medium))
                .buttonStyle(.borderless)
                .disabled(isRetrying)
            }
        }
        .padding(HubSpacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: HubRadius.inner, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// 工具列的更新鍵：每按一次都向伺服器重新讀取（不看快取），完成時依結果給觸覺回饋。
struct HubRefreshButton: View {
    enum Scope {
        /// 總覽（overview），總覽、工作區、記憶、任務共用。
        case overview
        /// Agent 管理（agents）。
        case agents
        /// 設定頁：兩個都讀。
        case all
    }

    var scope: Scope = .overview

    @Environment(HubStore.self) private var hub
    @State private var feedback = Feedback()

    private struct Feedback: Equatable {
        var count = 0
        var succeeded = true
    }

    private var isLoading: Bool {
        switch scope {
        case .overview: return hub.overview.isLoading
        case .agents: return hub.agents.isLoading
        case .all: return hub.overview.isLoading || hub.agents.isLoading
        }
    }

    private var hasError: Bool {
        switch scope {
        case .overview: return hub.overview.error != nil
        case .agents: return hub.agents.error != nil
        case .all: return hub.overview.error != nil || hub.agents.error != nil
        }
    }

    var body: some View {
        Button {
            Task {
                await refresh()
                feedback = Feedback(count: feedback.count + 1, succeeded: !hasError)
            }
        } label: {
            if isLoading {
                ProgressView()
            } else {
                Image(systemName: "arrow.clockwise")
            }
        }
        .disabled(isLoading)
        .accessibilityLabel(isLoading ? "正在更新" : "更新")
        .accessibilityIdentifier("refreshButton")
        .sensoryFeedback(trigger: feedback) { _, new in
            guard new.count > 0 else { return nil }
            return new.succeeded ? .success : .error
        }
    }

    private func refresh() async {
        switch scope {
        case .overview: await hub.refreshOverview()
        case .agents: await hub.refreshAgents()
        case .all: await hub.refreshOverviewAndAgents()
        }
    }
}

/// 小型讀取提示（比較版本這類計算中的畫面）。
struct HubLoadingPlaceholder: View {
    let text: String

    var body: some View {
        VStack(spacing: HubSpacing.s) {
            ProgressView()
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, HubSpacing.l * 3)
        .accessibilityElement(children: .combine)
    }
}

/// 資料時間說明：伺服器擷取時間＋這台 iPhone 取得的時間。
struct HubFreshnessFooter: View {
    let capturedAt: Date?
    let fetchedAt: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let capturedAt {
                Text("伺服器資料時間：\(HubTime.dateTime(capturedAt))")
            } else {
                Text("伺服器沒有提供資料時間")
            }
            if let fetchedAt {
                HubTimestampText(fetchedAt, prefix: "這台 iPhone 取得於 ")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// App 標誌：一個核心連著三個引擎（One AI, Multiple Engines）。
struct HubLogoMark: View {
    var size: CGFloat = 72

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.36, green: 0.50, blue: 0.72), Color(red: 0.20, green: 0.31, blue: 0.50)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Canvas { context, canvasSize in
                let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                let radius = canvasSize.width * 0.27
                let nodeRadius = canvasSize.width * 0.075
                var ring = Path()
                ring.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                context.stroke(ring, with: .color(.white.opacity(0.45)), lineWidth: canvasSize.width * 0.03)
                for index in 0..<3 {
                    let angle = Double(index) * 2 * .pi / 3 - .pi / 2
                    let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                    var spoke = Path()
                    spoke.move(to: center)
                    spoke.addLine(to: point)
                    context.stroke(spoke, with: .color(.white.opacity(0.35)), lineWidth: canvasSize.width * 0.02)
                    context.fill(Path(ellipseIn: CGRect(x: point.x - nodeRadius, y: point.y - nodeRadius, width: nodeRadius * 2, height: nodeRadius * 2)), with: .color(.white.opacity(0.9)))
                }
                let core = canvasSize.width * 0.12
                context.fill(Path(ellipseIn: CGRect(x: center.x - core, y: center.y - core, width: core * 2, height: core * 2)), with: .color(.white))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 頁內搜尋欄（不放進導覽列；任務頁切換分頁時導覽列才不會跟著變）。
struct HubSearchField: View {
    @Binding var text: String
    var prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: HubSpacing.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
                .accessibilityIdentifier("taskSearchField")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜尋")
            }
        }
        .padding(.horizontal, HubSpacing.s)
        .frame(minHeight: 36)
        .background(Color.hubInset, in: Capsule())
    }
}
