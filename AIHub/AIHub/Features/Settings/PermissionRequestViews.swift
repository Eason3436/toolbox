import SwiftUI
import HubKit

extension PermissionRequest.Risk {
    var tint: Color {
        switch self {
        case .safe: return .green
        case .risky: return .orange
        case .destructive: return .red
        case .unknown: return .secondary
        }
    }
}

extension PermissionRequest {
    /// 還在等核准、也還沒過期。
    func isAwaiting(at now: Date) -> Bool {
        state.isPending && !isExpired(at: now)
    }

    /// 等待中的在前，其餘照要求時間新的在前。
    static func sortedForDisplay(_ requests: [PermissionRequest], now: Date) -> [PermissionRequest] {
        requests.enumerated().sorted { lhs, rhs in
            let l = lhs.element.isAwaiting(at: now)
            let r = rhs.element.isAwaiting(at: now)
            if l != r { return l }
            switch (lhs.element.requestedAt, rhs.element.requestedAt) {
            case let (a?, b?) where a != b: return a > b
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    /// 分頁上的數字：等待核准的要求數（伺服器沒提供＝0）。
    static func awaitingCount(_ requests: [PermissionRequest]?, now: Date) -> Int {
        (requests ?? []).filter { $0.isAwaiting(at: now) }.count
    }
}

/// 設定 → 核准要求（唯讀）。只列伺服器回傳的要求；App 不能核准或拒絕，也不會改任何權限。
struct PermissionRequestsSection: View {
    /// nil＝伺服器的回應裡沒有這個欄位。
    let requests: [PermissionRequest]?

    var body: some View {
        Section {
            if let requests {
                if requests.isEmpty {
                    Text("目前沒有核准要求。")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("permissionEmpty")
                } else {
                    ForEach(PermissionRequest.sortedForDisplay(requests, now: .now)) { request in
                        NavigationLink(value: request) {
                            PermissionRequestRow(request: request)
                        }
                        .accessibilityIdentifier("permissionRequest-\(request.id)")
                    }
                }
            } else {
                Label("伺服器目前沒有提供核准要求。", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("permissionNotProvided")
            }
        } header: {
            Text("核准要求")
        } footer: {
            Text("只顯示伺服器回傳的要求。App 目前不能核准或拒絕（伺服器沒有開放這個功能），也不會改動任何權限。")
        }
    }
}

/// 一筆核准要求：風險、要做什麼、對象、誰要求、狀態、時間。
struct PermissionRequestRow: View {
    let request: PermissionRequest

    var body: some View {
        let expired = request.state.isPending && request.isExpired(at: .now)
        HStack(alignment: .top, spacing: HubSpacing.s) {
            Image(systemName: request.risk.systemImage)
                .font(.title3)
                .foregroundStyle(request.risk.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(request.action)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let target = request.target {
                    Text(target)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                HubFlowLayout(spacing: 6) {
                    if let agent = request.agent {
                        HubAgentLabel(agent, style: .compact)
                    }
                    HubBadge(text: expired ? "已過期" : request.state.label, systemImage: stateImage(expired: expired), tint: stateTint(expired: expired))
                    HubBadge(text: request.risk.label, tint: request.risk.tint)
                    if let at = request.requestedAt {
                        Text(HubTime.relative(at))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("看要求內容")
    }

    private func stateImage(expired: Bool) -> String {
        if expired { return "clock.badge.xmark" }
        switch request.state {
        case .pending: return "hourglass"
        case .approved: return "checkmark.circle"
        case .denied: return "xmark.circle"
        case .expired: return "clock.badge.xmark"
        case .revoked: return "arrow.uturn.backward.circle"
        case .unknown: return "questionmark.circle"
        }
    }

    private func stateTint(expired: Bool) -> Color {
        if expired { return .secondary }
        switch request.state {
        case .pending: return .orange
        case .approved: return .green
        case .denied: return .red
        default: return .secondary
        }
    }
}

/// 核准要求的內容（唯讀，沒有核准／拒絕鍵）。
struct PermissionRequestDetailView: View {
    let request: PermissionRequest

    var body: some View {
        let expired = request.state.isPending && request.isExpired(at: .now)
        List {
            Section {
                LabeledContent("要做什麼", value: request.action)
                if let target = request.target {
                    LabeledContent("對象", value: target)
                }
                LabeledContent("要求的 Agent") {
                    if let agent = request.agent {
                        HubAgentLabel(agent, style: .compact)
                    } else {
                        Text("沒有記錄")
                    }
                }
                LabeledContent("狀態", value: expired ? "已過期（等待核准時到期）" : request.state.label)
                // 用一段 Text 放圖示：LabeledContent 裡放 Label 會多出一行空白、分隔線也會對到標籤文字。
                LabeledContent("風險") {
                    Text("\(Image(systemName: request.risk.systemImage)) \(request.risk.label)")
                        .foregroundStyle(request.risk.tint)
                }
                LabeledContent("範圍", value: request.scope?.label ?? "沒有標示")
                if let at = request.requestedAt {
                    LabeledContent("要求時間", value: HubTime.dateTime(at))
                }
                if let expires = request.expiresAt {
                    LabeledContent("到期", value: HubTime.dateTime(expires))
                }
            }
            if let reason = request.reason {
                Section("原因") {
                    MarkdownView(reason)
                }
            }
            if let preview = request.preview {
                Section("預覽") {
                    Text(preview)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .accessibilityIdentifier("permissionPreview")
                }
            }
            Section {
                Label("App 不能核准或拒絕這個要求：伺服器沒有開放這個功能。請在發出要求的地方處理。", systemImage: "lock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("permissionReadOnlyNote")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("核准要求")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("permissionRequestDetail")
    }
}
