import SwiftData
import SwiftUI
import UIKit

/// 摘要卡片：放在標題與正文之間。收合時一行（有摘要就顯示前兩行），點一下展開；
/// 生成中卡片邊框有一圈慢慢流動的漸層，完成後停下。這個畫面只讀 SummaryService 的狀態，不在 View 裡跑模型。
struct IntelligenceSummaryView: View {
    let page: PageRecord
    /// 卡片下方「擷取待辦」
    var onExtractTasks: (() -> Void)?

    @Environment(SummaryService.self) private var service
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("summary.style") private var styleRaw = SummaryStyle.brief.rawValue
    @Query private var cache: [SummaryRecord]
    @State private var expanded = false
    @State private var completions = 0
    @State private var copied = false

    init(page: PageRecord, onExtractTasks: (() -> Void)? = nil) {
        self.page = page
        self.onExtractTasks = onExtractTasks
        let id = page.notionID
        _cache = Query(filter: #Predicate<SummaryRecord> { $0.pageID == id })
    }

    private var style: SummaryStyle { SummaryStyle(rawValue: styleRaw) ?? .brief }
    private var job: SummaryJob? { service.job(pageID: page.notionID, style: style) }

    enum DisplayState: Equatable {
        case idle
        case loading(String?)
        case streaming(String)
        case ready(text: String, date: Date)
        case stale(text: String, date: Date)
        case failed(String)
        case unavailable(String)
    }

    private var state: DisplayState {
        if let job {
            switch job.status {
            case .running: return job.partial.isEmpty ? .loading(job.note) : .streaming(job.partial)
            case .failed(let message): return .failed(message)
            case .finished: break
            }
        }
        if let record = cache.first(where: { $0.styleRaw == style.rawValue }) {
            let current = record.contentHash == page.contentHash && record.promptVersion == SummaryService.promptVersion
            return current ? .ready(text: record.text, date: record.generatedAt) : .stale(text: record.text, date: record.generatedAt)
        }
        if page.isExcluded { return .unavailable("這頁已排除在 AI 之外。") }
        let availability = IntelligenceService.availability
        if !availability.isAvailable { return .unavailable(availability.message) }
        if (page.plainText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .unavailable(page.hasContent ? "這頁沒有文字可以摘要。" : "內容下載完才能摘要。")
        }
        return .idle
    }

    private var isGenerating: Bool { job?.isRunning ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if expanded {
                expandedContent
                    .padding(.top, 12)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            } else if let preview = collapsedPreview {
                Text(preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.top, 8)
                    .transition(.opacity)
            }
        }
        .card(.plain, padding: 14)
        .overlay { GeneratingBorder(active: isGenerating) }
        .contentShape(.rect(cornerRadius: Metrics.cardCorner))
        .animation(Motion.expand(reduceMotion: reduceMotion), value: expanded)
        .animation(Motion.fade, value: isGenerating)
        .appFeedback(.impact(weight: .light), trigger: expanded)
        .appFeedback(.success, trigger: completions)
        .onChange(of: isGenerating) { wasRunning, running in
            if wasRunning, !running, case .ready = state { completions += 1 }
        }
    }

    /// 收合時：有摘要就露出前兩行，讓人知道點開會看到什麼
    private var collapsedPreview: String? {
        switch state {
        case .ready(let text, _), .stale(let text, _): text
        case .streaming(let text): text
        default: nil
        }
    }

    // MARK: - 標題列

    private var header: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                SummaryGlyph(animating: isGenerating)
                Text("摘要")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(statusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("摘要")
        .accessibilityValue(expanded ? "已展開" : "已收合")
        .accessibilityHint(expanded ? "收合摘要" : "展開並顯示這篇筆記的摘要")
    }

    private var statusText: String {
        switch state {
        case .idle: expanded ? "" : "點一下生成"
        case .loading, .streaming: "生成中"
        case .ready: style.label
        case .stale: "筆記有更新"
        case .failed: "沒有完成"
        case .unavailable: ""
        }
    }

    private func toggle() {
        expanded.toggle()
        guard expanded else { return }
        // 第一次展開：有有效快取就直接顯示；沒有才生成。過期的摘要先顯示，讓使用者決定要不要更新
        if case .idle = state { service.generate(page: page, style: style) }
    }

    // MARK: - 展開內容

    @ViewBuilder
    private var expandedContent: some View {
        switch state {
        case .idle:
            GeneratingLines(animating: false)
        case .loading(let note):
            VStack(alignment: .leading, spacing: 12) {
                GeneratingLines(animating: !reduceMotion)
                HStack {
                    Text(note ?? "正在閱讀筆記")
                    Spacer()
                    Button("停止", action: cancel)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("正在生成摘要")
        case .streaming(let text):
            VStack(alignment: .leading, spacing: 12) {
                summaryText(text)
                HStack {
                    Spacer()
                    Button("停止", action: cancel)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        case .ready(let text, let date):
            VStack(alignment: .leading, spacing: 12) {
                summaryText(text)
                footer(text: text, date: date, stale: false)
            }
        case .stale(let text, let date):
            VStack(alignment: .leading, spacing: 12) {
                summaryText(text)
                    .foregroundStyle(.secondary)
                Label("筆記在這份摘要之後有更新，內容可能不是最新的。", systemImage: "clock.arrow.circlepath")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                footer(text: text, date: date, stale: true)
            }
        case .failed(let message):
            HStack(alignment: .firstTextBaseline) {
                Label(message, systemImage: "exclamationmark.circle")
                Spacer()
                Button("重試") {
                    service.dismissFailure(pageID: page.notionID, style: style)
                    service.generate(page: page, style: style)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        case .unavailable(let message):
            Label(message, systemImage: "info.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// 摘要沿用正文字體與行距
    private func summaryText(_ text: String) -> some View {
        Text(text)
            .font(Typography.body)
            .lineSpacing(4)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func footer(text: String, date: Date, stale: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack(spacing: 0) {
                Text("Apple Intelligence · \(date.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 2) {
                    Button {
                        UIPasteboard.general.string = text
                        copied.toggle()
                    } label: {
                        Image(systemName: "doc.on.doc").frame(width: 34, height: 30)
                    }
                    .accessibilityLabel("拷貝摘要")
                    .appFeedback(.success, trigger: copied)
                    Button {
                        service.generate(page: page, style: style)
                    } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 34, height: 30)
                    }
                    .accessibilityLabel(stale ? "更新摘要" : "重新生成")
                    .disabled(!IntelligenceService.availability.isAvailable)
                    Menu {
                        Picker("摘要形式", selection: styleBinding) {
                            ForEach(SummaryStyle.allCases) { Text($0.label).tag($0) }
                        }
                        if let onExtractTasks {
                            Divider()
                            Button(action: onExtractTasks) {
                                Label("擷取待辦事項", systemImage: "checklist")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 34, height: 30)
                    }
                    .accessibilityLabel("更多")
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
                .tint(.secondary)
            }
        }
    }

    /// 換摘要形式：那個形式已有有效快取就直接顯示，沒有才生成
    private var styleBinding: Binding<SummaryStyle> {
        Binding(
            get: { style },
            set: { newStyle in
                styleRaw = newStyle.rawValue
                let hasCache = cache.contains { $0.styleRaw == newStyle.rawValue }
                if !hasCache { service.generate(page: page, style: newStyle) }
            }
        )
    }

    private func cancel() {
        service.cancel(pageID: page.notionID, style: style)
    }
}

/// 摘要用的柔和漸層（圖示、生成中的邊框、生成中的線條共用）
enum SummaryPalette {
    static let colors: [Color] = [
        Color(red: 0.96, green: 0.62, blue: 0.45),
        Color(red: 0.90, green: 0.50, blue: 0.68),
        Color(red: 0.62, green: 0.52, blue: 0.90),
        Color(red: 0.42, green: 0.66, blue: 0.92),
        Color(red: 0.96, green: 0.62, blue: 0.45),
    ]
}

/// 摘要圖示：低飽和漸層，生成中慢慢流動（減少動態效果時不動）
struct SummaryGlyph: View {
    var animating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !animating || reduceMotion)) { context in
            let angle = animating && !reduceMotion ? context.date.timeIntervalSinceReferenceDate * 120 : 0
            Image(systemName: "sparkles")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AngularGradient(colors: SummaryPalette.colors, center: .center, angle: .degrees(angle)))
                .frame(width: 26, height: 26)
                .background {
                    Circle()
                        .fill(AngularGradient(colors: SummaryPalette.colors, center: .center, angle: .degrees(angle)))
                        .opacity(0.14)
                }
        }
        .accessibilityHidden(true)
    }
}

/// 生成中：卡片邊框一圈慢慢轉動的漸層；減少動態效果時是靜止的淡色邊框
private struct GeneratingBorder: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if active {
            TimelineView(.animation(paused: reduceMotion)) { context in
                let angle = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate * 90
                RoundedRectangle(cornerRadius: Metrics.cardCorner, style: .continuous)
                    .strokeBorder(AngularGradient(colors: SummaryPalette.colors, center: .center, angle: .degrees(angle)), lineWidth: 1.5)
                    .opacity(0.8)
            }
            .allowsHitTesting(false)
            .transition(.opacity)
            .accessibilityHidden(true)
        }
    }
}

/// 生成中：三條柔和漸層流動的線，不擋原文
private struct GeneratingLines: View {
    var animating: Bool

    var body: some View {
        TimelineView(.animation(paused: !animating)) { context in
            let phase = animating ? (context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6)) / 1.6 : 0.3
            VStack(alignment: .leading, spacing: 10) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule()
                        .fill(LinearGradient(
                            stops: [
                                .init(color: .secondary.opacity(0.10), location: 0),
                                .init(color: SummaryPalette.colors[2].opacity(0.28), location: phase),
                                .init(color: .secondary.opacity(0.10), location: min(1, phase + 0.35)),
                            ],
                            startPoint: .leading, endPoint: .trailing))
                        .frame(height: 12)
                        .frame(maxWidth: index == 2 ? 180 : .infinity)
                }
            }
        }
    }
}
