import SwiftUI

/// 「3 個／5 個／專注」：零碎時間背幾個，或整段時間背完。全部走同一個複習畫面和 FSRS
struct StudyStartButtons: View {
    /// 這一區有幾個字（0 就不能開始）
    let available: Int
    let start: (StudyBatch) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(StudyBatch.options, id: \.self) { batch in
                Button {
                    start(batch)
                } label: {
                    Label(batch.title, systemImage: batch.systemImage)
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(batch == .focus ? Color.er.primary : Color.er.textSecondary)
                .disabled(available == 0)
                .accessibilityLabel(batch.accessibilityTitle)
            }
        }
        .padding(.vertical, 2)
    }
}

extension StudyBatch {
    var systemImage: String {
        switch self {
        case .quick: "bolt"
        case .focus: "scope"
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .quick(let n): "快速背 \(n) 個"
        case .focus: "專注背完"
        }
    }
}

/// 上次沒背完的那一輪：繼續或放棄
struct ResumeSessionRow: View {
    let snapshot: ReviewSessionSnapshot
    let resume: () -> Void
    let discard: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.row) {
            Image(systemName: "arrow.clockwise")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.er.primary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("上次沒背完")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.er.text)
                Text("\(snapshot.scope.title) · 還剩 \(snapshot.remainingIDs.count) 個")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Color.er.textSecondary)
            }
            Spacer(minLength: 8)
            Button("放棄", role: .destructive, action: discard)
                .buttonStyle(.borderless)
                .font(.subheadline)
                .foregroundStyle(Color.er.textSecondary)
            Button("繼續", action: resume)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
        }
        .accessibilityElement(children: .contain)
    }
}

/// 考試日：「12月5日 週五」＋「3 天後考試」
enum ExamDateText {
    static func date(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().weekday(.abbreviated))
    }

    static func countdown(to examDate: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let examDate else { return "沒有考試日" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: examDate)).day ?? 0
        switch days {
        case ..<0: return "已考完"
        case 0: return "今天考試"
        case 1: return "明天考試"
        default: return "\(days.formatted()) 天後考試"
        }
    }

    /// 排定日：今天以外顯示「12/1」這種短日期
    static func shortDay(_ date: Date) -> String {
        date.formatted(.dateTime.month(.defaultDigits).day())
    }
}

/// 考前清單的今日／逾期／未安排數字（清單總覽、首頁共用）
struct ExamCountsLine: View {
    let counts: ExamStudyPlanner.Counts

    var body: some View {
        HStack(spacing: 10) {
            item("今日", counts.today, color: Color.er.text)
            item("逾期", counts.overdue, color: counts.overdue > 0 ? Color.er.danger : Color.er.textSecondary)
            if counts.unscheduled > 0 {
                item("未安排", counts.unscheduled, color: Color.er.textSecondary)
            }
        }
        .font(.caption)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private func item(_ title: String, _ value: Int, color: Color) -> some View {
        HStack(spacing: 3) {
            Text(title)
                .foregroundStyle(Color.er.textSecondary)
            Text(value, format: .number)
                .fontWeight(.semibold)
                .foregroundStyle(color)
        }
    }
}
