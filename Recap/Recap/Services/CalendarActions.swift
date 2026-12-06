import EventKit
import EventKitUI
import SwiftUI

/// 把行程加到「行事曆」（用系統的新增畫面，不需要讀取權限）。
@MainActor
enum CalendarActions {
    static let store = EKEventStore()

    /// 從文字找日期時間（例如「明天下午三點」「11/20 14:00」）。
    static func detectDate(in text: String) -> (date: Date, hasTime: Bool)? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = detector.firstMatch(in: text, options: [], range: range), let date = match.date else { return nil }
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        // 沒寫時間時 NSDataDetector 通常給中午 12:00
        let hasTime = !(comps.hour == 12 && comps.minute == 0)
        return (date, hasTime)
    }

    /// 準備一個行事曆事件（交給系統的編輯畫面讓使用者確認）。
    static func draftEvent(_ text: String, notes: String?) -> EKEvent {
        let event = EKEvent(eventStore: store)
        event.title = text
        event.notes = notes
        if let found = detectDate(in: text) {
            if found.hasTime {
                event.startDate = found.date
                event.endDate = found.date.addingTimeInterval(3600)
            } else {
                event.isAllDay = true
                event.startDate = Calendar.current.startOfDay(for: found.date)
                event.endDate = event.startDate.addingTimeInterval(3600)
            }
        } else {
            let start = Calendar.current.nextDate(after: .now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? .now
            event.startDate = start
            event.endDate = start.addingTimeInterval(3600)
        }
        return event
    }
}

/// 系統的新增行程畫面（不需要行事曆讀取權限）。
struct EventEditor: UIViewControllerRepresentable {
    let event: EKEvent
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let controller = EKEventEditViewController()
        controller.eventStore = CalendarActions.store
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: EKEventEditViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }
        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            dismiss()
        }
    }
}

private struct EventDraft: Identifiable {
    let id = UUID()
    let event: EKEvent
}

/// 待辦清單：每項可以加到行事曆（1.7.0 起不再加到提醒事項）。
struct TodoList: View {
    let items: [String]
    /// 放進備註的來源說明，例如「Recap 11/4 課堂：經濟學」
    var source: String? = nil
    @State private var draft: EventDraft?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 6))
                        .foregroundStyle(.tint)
                        .frame(width: 14)
                    Text(item).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button {
                        Haptics.tap()
                        draft = EventDraft(event: CalendarActions.draftEvent(item, notes: source))
                    } label: {
                        Image(systemName: "calendar.badge.plus").font(.body).foregroundStyle(.tint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("加到行事曆")
                }
            }
        }
        .sheet(item: $draft) { draft in
            EventEditor(event: draft.event).ignoresSafeArea()
        }
    }
}
