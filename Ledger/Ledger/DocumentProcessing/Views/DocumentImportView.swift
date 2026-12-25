import SwiftUI
import SwiftData

/// 匯入一份檔案：掃描動畫 → 字元排成交易列 → 預覽確認 → 寫入
struct DocumentImportView: View {
    let source: DocumentSource

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model = DocumentProcessingViewModel()
    @State private var assets: DocumentScanAssets?
    @State private var documentFrame: CGRect = .zero
    @State private var isAssembled = false
    @State private var summary: ImportCommitter.Summary?
    @State private var confirmsLeaving = false

    private var batch: ImportBatch? {
        if case .batch(let batch) = model.outcome { return batch }
        return nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Palette.background.ignoresSafeArea()
                if let summary {
                    ImportDoneView(summary: summary) { dismiss() }
                        .transition(.opacity)
                } else if let batch, isAssembled {
                    ImportPreviewView(batch: batch, errorText: model.errorText, update: { model.updateBatch($0) }, onCommit: commit)
                        .transition(.opacity)
                } else if let batch, model.isSettled, let assets, !reduceMotion, !batch.rows.isEmpty {
                    RowAssemblyView(assets: assets, rows: batch.rows, onFinished: showPreview)
                        .transition(.identity)
                } else {
                    DocumentProcessingView(model: model, dismissTitle: "關閉", assets: $assets, documentFrame: $documentFrame,
                                           onDismiss: { dismiss() }) { EmptyView() }
                        .transition(.identity)
                }
            }
            .navigationTitle(title)
            .navigationSubtitle(source.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if summary == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("取消", role: .cancel, action: cancel) }
                }
            }
            .confirmationDialog("不匯入這份檔案？", isPresented: $confirmsLeaving, titleVisibility: .visible) {
                Button("不匯入", role: .destructive) { dismiss() }
            } message: {
                Text("你在預覽裡的修改不會留下來。")
            }
        }
        .interactiveDismissDisabled(isAssembled && summary == nil)
        .onChange(of: model.isSettled) { _, settled in
            // 沒有動畫要接（減少動態效果、空檔案）：直接進預覽
            if settled, let batch, reduceMotion || assets == nil || batch.rows.isEmpty { showPreview() }
        }
        .task { model.start(source, displayScale: displayScale) }
        .onDisappear { model.close() }
    }

    private var title: String {
        if summary != nil { return "匯入完成" }
        return isAssembled ? "匯入預覽" : "匯入檔案"
    }

    private func showPreview() {
        withAnimation(.easeInOut(duration: 0.25)) { isAssembled = true }
    }

    private func cancel() {
        if let batch, isAssembled, batch.rows.contains(where: \.isEdited) {
            confirmsLeaving = true
        } else {
            model.cancel()
            dismiss()
        }
    }

    private func commit() {
        guard let batch, let result = model.save({ try ImportCommitter.commit(batch) }) else { return }
        Haptics.shared.success()
        withAnimation(.easeInOut(duration: 0.25)) { summary = result }
    }
}

private struct ImportDoneView: View {
    let summary: ImportCommitter.Summary
    var onDone: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(summary.entries > 0 ? "已匯入 \(summary.entries) 筆" : "匯入完成", systemImage: "checkmark.circle.fill")
        } description: {
            if !summary.detail.isEmpty { Text(summary.detail) }
        } actions: {
            Button("完成", action: onDone).buttonStyle(.glassProminent).controlSize(.large)
        }
    }
}
