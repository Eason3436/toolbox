import SwiftData
import SwiftUI
import UIKit

/// Safari 式摘要入口：固定在標題與正文之間，預設收合成一行；展開後摘要直接出現在原頁面，正文自然往下移。
/// 這個畫面只讀 SummaryService 的狀態，不在 View 裡跑模型。
struct IntelligenceSummaryView: View {
    let page: PageRecord

    @Environment(SummaryService.self) private var service
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("summary.style") private var styleRaw = SummaryStyle.brief.rawValue
    @Query private var cache: [SummaryRecord]
    @State private var expanded = false
    @State private var completions = 0
    @State private var copied = false

    init(page: PageRecord) {
        self.page = page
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
                    .padding(.top, 10)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .animation(Motion.expand(reduceMotion: reduceMotion), value: expanded)
        .appFeedback(.impact(weight: .light), trigger: expanded)
        .appFeedback(.success, trigger: completions)
        .onChange(of: isGenerating) { wasRunning, running in
            if wasRunning, !running, case .ready = state { completions += 1 }
        }
    }

    // MARK: - 收合列

    private var header: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                SummaryGlyph(animating: isGenerating)
                Text("摘要")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if !expanded, isGenerating {
                    Text("生成中")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                } else if !expanded, case .stale = state {
                    Text("可更新")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
            }
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("摘要")
        .accessibilityValue(expanded ? "已展開" : "已收合")
        .accessibilityHint(expanded ? "收合摘要" : "展開並顯示這篇筆記的摘要")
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
            VStack(alignment: .leading, spacing: 10) {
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
            VStack(alignment: .leading, spacing: 10) {
                summaryText(text)
                HStack {
                    Text("生成中")
                    Spacer()
                    Button("停止", action: cancel)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        case .ready(let text, let date):
            VStack(alignment: .leading, spacing: 10) {
                summaryText(text)
                footer(text: text, date: date, stale: false)
            }
        case .stale(let text, let date):
            VStack(alignment: .leading, spacing: 10) {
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
        VStack(alignment: .leading, spacing: 8) {
            Text("由 Apple Intelligence 生成 · \(date.formatted(.relative(presentation: .named)))")
                .font(.caption)
                .foregroundStyle(.tertiary)
            HStack(spacing: 16) {
                Button {
                    UIPasteboard.general.string = text
                    copied.toggle()
                } label: {
                    Label("拷貝", systemImage: "doc.on.doc")
                }
                .appFeedback(.success, trigger: copied)
                Button {
                    service.generate(page: page, style: style)
                } label: {
                    Label(stale ? "更新摘要" : "重新生成", systemImage: "arrow.clockwise")
                }
                .disabled(!IntelligenceService.availability.isAvailable)
                Menu {
                    Picker("摘要形式", selection: styleBinding) {
                        ForEach(SummaryStyle.allCases) { Text($0.label).tag($0) }
                    }
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
            }
            .labelStyle(.titleAndIcon)
            .font(.footnote)
            .buttonStyle(.borderless)
            .tint(.secondary)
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

/// 摘要圖示：低飽和漸層，生成中慢慢流動（減少動態效果時不動）
struct SummaryGlyph: View {
    var animating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let colors: [Color] = [
        Color(red: 0.96, green: 0.62, blue: 0.45),
        Color(red: 0.90, green: 0.50, blue: 0.68),
        Color(red: 0.62, green: 0.52, blue: 0.90),
        Color(red: 0.42, green: 0.66, blue: 0.92),
        Color(red: 0.96, green: 0.62, blue: 0.45),
    ]

    var body: some View {
        TimelineView(.animation(paused: !animating || reduceMotion)) { context in
            let angle = animating && !reduceMotion ? context.date.timeIntervalSinceReferenceDate * 120 : 0
            Image(systemName: "sparkles")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AngularGradient(colors: Self.colors, center: .center, angle: .degrees(angle)))
                .frame(width: 26, height: 26)
                .background {
                    Circle()
                        .fill(AngularGradient(colors: Self.colors, center: .center, angle: .degrees(angle)))
                        .opacity(0.14)
                }
        }
        .accessibilityHidden(true)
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
                                .init(color: Color(red: 0.62, green: 0.52, blue: 0.90).opacity(0.28), location: phase),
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
