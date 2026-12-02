import SwiftUI

struct QuickRecapSheet: View {
    @Environment(QuickRecap.self) private var quick
    @Environment(\.dismiss) private var dismiss
    @State private var showTranscript = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let range = quick.range {
                        Text("\(range.lowerBound.hm)–\(range.upperBound.hm)")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    switch quick.state {
                    case .idle, .working:
                        VStack(spacing: 12) {
                            ThinkingIndicator(activity: .summarizing, large: true)
                            if case .working(let text) = quick.state { Text(text).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 160)
                    case .failed(let message):
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        Button("再試一次") { Task { await quick.run(minutes: quick.minutes) } }.buttonStyle(.glass)
                    case .done:
                        if let note = quick.note {
                            Label(note, systemImage: "arrow.triangle.merge")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if let d = quick.digest {
                            Text(d.title).font(.title2.bold())
                            if !d.points.isEmpty { BulletList(items: d.points) }
                            if !d.questions.isEmpty {
                                Text("老師提問").font(.headline).padding(.top, 4)
                                ForEach(d.questions, id: \.self) { qa in
                                    QuestionCard(qa: qa)
                                }
                            }
                            if !d.todos.isEmpty {
                                Text("待辦").font(.headline).padding(.top, 4)
                                TodoList(items: d.todos, source: "Recap 最近 \(quick.minutes) 分鐘")
                            }
                        }
                    }
                    if !quick.transcript.isEmpty, quick.state == .done {
                        DisclosureGroup("逐字稿", isExpanded: $showTranscript) {
                            Text(quick.transcript).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        .padding(.top, 8)
                    }
                }
                .padding(20)
            }
            .navigationTitle("最近 \(quick.minutes) 分鐘重點")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 老師問的問題：問題、中文參考答案，英文問題再附英文回答
private struct QuestionCard: View {
    let qa: LectureQA

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(qa.question).font(.body.weight(.semibold))
            } icon: {
                Image(systemName: "questionmark.bubble.fill").foregroundStyle(Theme.lecture)
            }
            if !qa.answerEnglish.isEmpty {
                Text(qa.answerEnglish)
                    .padding(.leading, 28)
            }
            if !qa.answer.isEmpty {
                Text(qa.answer)
                    .foregroundStyle(qa.answerEnglish.isEmpty ? .primary : .secondary)
                    .padding(.leading, 28)
            }
        }
        .textSelection(.enabled)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 18))
    }
}
