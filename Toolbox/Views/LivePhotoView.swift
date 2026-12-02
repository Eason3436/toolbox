import SwiftUI
import PhotosUI

struct LivePhotoView: View {
    /// 從首頁帶進來的原況照片識別碼。
    let identifiers: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var done = false
    @State private var deleteOriginals = true
    @State private var running = false
    @State private var progress = (0, 0)
    @State private var summary: LivePhotoService.Summary?
    @State private var accessDenied = false

    var body: some View {
        NavigationStack {
        Form {
            Section {
                Label {
                    Text("把原況照片的影片部分拿掉，只留下照片。每張大約可以省 2～3 MB。")
                } icon: {
                    Image(systemName: "livephoto.slash")
                }
                Label {
                    Text("會保留原始照片、景深（人像）、拍攝時間、地點、我的最愛與所在相簿，並盡量保留編輯與攝影風格。")
                } icon: {
                    Image(systemName: "checkmark.seal")
                }
            }

            Section {
                LabeledContent("要處理的原況照片", value: "\(identifiers.count) 張")
                Toggle("完成後刪除原本的原況照片", isOn: $deleteOriginals)
            } footer: {
                Text("刪除的照片會先移到「最近刪除」，清空之後空間才會真的釋放。")
            }

            Section {
                Button {
                    Task { await start() }
                } label: {
                    HStack {
                        Spacer()
                        if running {
                            ProgressView()
                            Text("  \(progress.0)/\(progress.1)")
                                .monospacedDigit()
                        } else {
                            Text("開始轉換").bold()
                        }
                        Spacer()
                    }
                }
                .disabled(identifiers.isEmpty || running || done)
            }

            if accessDenied {
                Section {
                    Label("需要完整的照片存取權限，請到「設定 › 工具箱 › 照片」改成「完整取用」。",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.tbWarning)
                }
            }

            if let summary {
                Section("結果") {
                    LabeledContent("已轉換", value: "\(summary.converted) 張")
                    if summary.skipped > 0 {
                        LabeledContent("不是原況照片，略過", value: "\(summary.skipped) 張")
                    }
                    if summary.lostEdits > 0 {
                        Text("有 \(summary.lostEdits) 張的編輯無法保留成可再調整的形式，已改存成編輯後的樣子。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if summary.deleted {
                        Text("原本的原況照片已移到「最近刪除」。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(summary.failures, id: \.self) { failure in
                        Text(failure)
                            .font(.footnote)
                            .foregroundStyle(Color.tbDanger)
                    }
                }
            }
        }
        .tbGroundBackground()
        .navigationTitle("原況照片瘦身")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
                    .disabled(running)
            }
        }
        }
        .interactiveDismissDisabled(running)
    }

    private func start() async {
        guard await LivePhotoService.requestAccess() else {
            accessDenied = true
            return
        }
        accessDenied = false
        guard !identifiers.isEmpty else { return }
        running = true
        summary = nil
        let background = BackgroundWork.begin(title: "原況照片瘦身", subtitle: "共 \(identifiers.count) 張",
                                             systemImage: "livephoto")
        let ids = identifiers
        let delete = deleteOriginals
        let work = Task {
            await LivePhotoService.convert(identifiers: ids, deleteOriginals: delete) { done, total in
                background.update(fraction: Double(done - 1) / Double(Swift.max(total, 1)))
                background.update(subtitle: "第 \(done)/\(total) 張")
                Task { @MainActor in progress = (done, total) }
            }
        }
        // 系統收回背景時間時，停掉轉換，不要在背景繼續跑。
        background.onExpiration { work.cancel() }
        let result = await work.value
        background.finish(success: result.failures.isEmpty)
        summary = result
        running = false
        done = true
    }
}
