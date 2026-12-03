import SwiftUI
import SwiftData

/// 改考試日／重新安排：先挑日子，看每天前後各排幾個字，確認了才重排。已完成的字不動
struct ExamRescheduleSheet: View {
    let deck: Deck

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var examDate: Date
    @State private var pending: [Date?] = []
    @State private var didConfirm = false

    private let now = Date()

    init(deck: Deck) {
        self.deck = deck
        let calendar = Calendar.current
        let fallback = calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: Date())) ?? Date()
        _examDate = State(initialValue: deck.examDate.map { calendar.startOfDay(for: $0) } ?? fallback)
    }

    /// 快選：明天起 30 天
    private var quickDays: [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        return (1...30).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    var body: some View {
        let comparison = ExamStudyPlanner.comparison(pending: pending, now: now, examDate: examDate)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.stack) {
                    datePicker
                    summary(comparison)
                    if comparison.count > 0 {
                        ComparisonCard(comparison: comparison, now: now)
                    }
                }
                .padding(.horizontal, Theme.Spacing.page)
                .padding(.bottom, 24)
            }
            .erPageBackground()
            .navigationTitle("改考試日")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: confirm) {
                    Text(comparison.count > 0 ? "確認重排" : "改考試日")
                        .font(.headline)
                        .foregroundStyle(Color.er.onPrimary)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.glassProminent)
                .padding(.horizontal, Theme.Spacing.page)
                .padding(.bottom, 8)
            }
            .onAppear(perform: loadPending)
            .sensoryFeedback(.selection, trigger: examDate)
            .sensoryFeedback(.success, trigger: didConfirm) { _, new in new }
        }
        .presentationDragIndicator(.visible)
    }

    // MARK: 日期

    private var datePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("考試日")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.er.text)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(quickDays, id: \.self) { day in
                            dayChip(day)
                                .id(day)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                .onAppear {
                    proxy.scrollTo(examDate, anchor: .center)
                }
            }
            DatePicker("其他日期", selection: dateBinding, in: Calendar.current.startOfDay(for: now)..., displayedComponents: .date)
                .font(.subheadline)
                .foregroundStyle(Color.er.textSecondary)
        }
        .erCard()
    }

    private var dateBinding: Binding<Date> {
        Binding {
            examDate
        } set: { date in
            withAnimation(.snappy(duration: 0.25)) {
                examDate = Calendar.current.startOfDay(for: date)
            }
        }
    }

    private func dayChip(_ day: Date) -> some View {
        let isSelected = Calendar.current.isDate(day, inSameDayAs: examDate)
        return Button {
            dateBinding.wrappedValue = day
        } label: {
            VStack(spacing: 2) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.caption2)
                Text(day.formatted(.dateTime.day()))
                    .numberFont(17, relativeTo: .headline, weight: .semibold)
                Text(day.formatted(.dateTime.month(.abbreviated)))
                    .font(.caption2)
            }
            .foregroundStyle(isSelected ? Color.er.onPrimary : Color.er.text)
            .frame(width: 48, height: 64)
            .background(isSelected ? Color.er.primary : Color.er.fill,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ExamDateText.date(day))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: 說明

    private func summary(_ comparison: ExamStudyPlanner.Comparison) -> some View {
        let days = comparison.days.filter { $0.after > 0 }
        let quotas = days.map(\.after)
        return VStack(alignment: .leading, spacing: 6) {
            Text(ExamDateText.countdown(to: examDate, now: now))
                .font(.title3.weight(.bold))
                .foregroundStyle(Color.er.text)
            Group {
                if comparison.count == 0 {
                    Text("沒有未完成的字，只改考試日。")
                } else if let first = days.first?.day, let last = days.last?.day,
                          let low = quotas.min(), let high = quotas.max() {
                    let range = low == high ? "\(high.formatted()) 個" : "\(low.formatted())–\(high.formatted()) 個"
                    Text("未完成的 \(comparison.count.formatted()) 個字重新平均排到 \(ExamDateText.shortDay(first))–\(ExamDateText.shortDay(last))，每天 \(range)。")
                } else {
                    Text("考試日已到，沒有日子可以排：未完成的 \(comparison.count.formatted()) 個字會放在「尚未安排」。")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Color.er.textSecondary)
            if comparison.overdueBefore + comparison.unscheduledBefore > 0 {
                Text(notes(comparison))
                    .font(.caption)
                    .foregroundStyle(Color.er.textTertiary)
            }
        }
        .monospacedDigit()
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    private func notes(_ comparison: ExamStudyPlanner.Comparison) -> String {
        var parts: [String] = []
        if comparison.overdueBefore > 0 { parts.append("逾期的 \(comparison.overdueBefore.formatted()) 個") }
        if comparison.unscheduledBefore > 0 { parts.append("還沒排的 \(comparison.unscheduledBefore.formatted()) 個") }
        return parts.joined(separator: "、") + "也一起重新排。已完成的不變。"
    }

    // MARK: 動作

    private func loadPending() {
        pending = ExamAssignments.links(of: deck, in: context)
            .filter { $0.assignmentCompletedAt == nil && ($0.card.map { !$0.isRetired } ?? false) }
            .map(\.scheduledDate)
    }

    private func confirm() {
        deck.examDate = Calendar.current.startOfDay(for: examDate)
        ExamAssignments.reschedule(deck, in: context)
        try? context.save()
        didConfirm = true
        dismiss()
    }
}

/// 每天前後各排幾個：原本的淡、改了以後的實心
private struct ComparisonCard: View {
    let comparison: ExamStudyPlanner.Comparison
    let now: Date

    var body: some View {
        let peak = max(comparison.days.map { max($0.before, $0.after) }.max() ?? 0, comparison.overdueBefore, 1)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("每天的份量")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.er.text)
                Spacer()
                legend("原本", color: Color.er.outline)
                legend("改了以後", color: Color.er.info)
            }
            .padding(.bottom, 10)

            if comparison.overdueBefore > 0 {
                row(label: "逾期", before: comparison.overdueBefore, after: 0, peak: peak, labelColor: Color.er.ratingHard)
            }
            ForEach(comparison.days) { day in
                row(label: Calendar.current.isDate(day.day, inSameDayAs: now) ? "今天" : ExamDateText.shortDay(day.day),
                    before: day.before, after: day.after, peak: peak, labelColor: Color.er.textSecondary)
            }
            if comparison.unscheduledBefore > 0 || comparison.unscheduledAfter > 0 {
                row(label: "未安排", before: comparison.unscheduledBefore, after: comparison.unscheduledAfter,
                    peak: max(peak, comparison.unscheduledBefore, comparison.unscheduledAfter), labelColor: Color.er.textSecondary)
            }
        }
        .erCard()
    }

    private func legend(_ title: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Capsule().fill(color).frame(width: 12, height: 6)
            Text(title)
                .font(.caption2)
                .foregroundStyle(Color.er.textSecondary)
        }
        .accessibilityHidden(true)
    }

    private func row(label: String, before: Int, after: Int, peak: Int, labelColor: Color) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(labelColor)
                .frame(width: 44, alignment: .leading)
            GeometryReader { proxy in
                let unit = proxy.size.width / CGFloat(peak)
                VStack(alignment: .leading, spacing: 2) {
                    Capsule()
                        .fill(Color.er.outline)
                        .frame(width: max(before > 0 ? 4 : 0, unit * CGFloat(before)), height: 5)
                    Capsule()
                        .fill(Color.er.info)
                        .frame(width: max(after > 0 ? 4 : 0, unit * CGFloat(after)), height: 7)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 18)
            HStack(spacing: 3) {
                Text(before, format: .number)
                    .foregroundStyle(Color.er.textTertiary)
                Image(systemName: "arrow.forward")
                    .imageScale(.small)
                    .foregroundStyle(Color.er.textTertiary)
                Text(after, format: .number)
                    .fontWeight(.semibold)
                    .foregroundStyle(after != before ? Color.er.text : Color.er.textSecondary)
            }
            .font(.caption)
            .monospacedDigit()
            .frame(width: 64, alignment: .trailing)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label)：原本 \(before) 個，改成 \(after) 個")
        .animation(.spring(duration: 0.3), value: after)
    }
}

#Preview("淺色") {
    let container = PreviewData.container
    let deck = (try? container.mainContext.fetch(FetchDescriptor<Deck>()))?.first { $0.id == "custom:exam-preview" }
    Color.clear
        .sheet(isPresented: .constant(true)) {
            if let deck { ExamRescheduleSheet(deck: deck) }
        }
        .previewEnvironment()
}

#Preview("深色") {
    let container = PreviewData.container
    let deck = (try? container.mainContext.fetch(FetchDescriptor<Deck>()))?.first { $0.id == "custom:exam-preview" }
    Color.clear
        .sheet(isPresented: .constant(true)) {
            if let deck { ExamRescheduleSheet(deck: deck) }
        }
        .previewEnvironment()
        .preferredColorScheme(.dark)
}
