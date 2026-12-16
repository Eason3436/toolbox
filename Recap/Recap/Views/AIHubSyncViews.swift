import SwiftUI

/// 設定 → AI Hub 同步：自動同步開關、測試連線、補傳舊課。
struct AIHubSyncSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(RecapStore.self) private var store
    @State private var testing = false
    @State private var testResult: (ok: Bool, message: String)?
    private var sync: AIHubSync { .shared }

    var body: some View {
        @Bindable var settings = settings
        // 讀 store 讓課堂一變就重算數字
        let _ = store.dayKeys.count
        let overview = sync.overview()
        Form {
            Section {
                Toggle("課堂整理好後自動同步", isOn: $settings.aihubAutoSync)
                    .disabled(!settings.canAIHubSync)
            } footer: {
                Text("轉好文字、Claude 校正完、筆記做好之後，自動把這堂課送到 AI Hub，其他 AI 也讀得到。只傳科目、日期、標題、錄音編號、校正版逐字稿（附版本）、課堂筆記和重點；不傳錄音檔、原始辨識，也不傳全天錄音。沒有網路或同步失敗時，App 裡照樣可以看、可以播。")
            }
            .listRowBackground(Theme.card)

            if !settings.canAIHubSync {
                Section {
                    NavigationLink {
                        SyncSettingsView()
                    } label: {
                        Label("先連上 Supabase 專案", systemImage: "link")
                    }
                } footer: {
                    Text("AI Hub 同步用的是「Muse 同步」那組專案網址和這支手機的私人 Token，連線一次就好；「同步給 Muse」開關不用打開。")
                }
                .listRowBackground(Theme.card)
            } else {
                Section {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack {
                            Text(testing ? "測試中…" : "測試連線")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(testing)
                    if let testResult {
                        Label(testResult.message, systemImage: testResult.ok ? "checkmark.circle" : "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(testResult.ok ? Color.secondary : Color.orange)
                    }
                } header: {
                    Text("連線")
                }
                .listRowBackground(Theme.card)

                Section {
                    LabeledContent("已同步", value: "\(overview.synced.formatted()) 堂")
                    LabeledContent("待同步", value: "\(overview.pending.formatted()) 堂")
                    if overview.failed > 0 {
                        LabeledContent("上次失敗", value: "\(overview.failed.formatted()) 堂")
                    }
                    if let progress = sync.progress {
                        ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                            Text("同步中 \(progress.done.formatted())／\(progress.total.formatted())").font(.footnote)
                        }
                    } else {
                        Button(overview.pending > 0 ? "補傳 \(overview.pending.formatted()) 堂課" : "全部都同步了") {
                            Task {
                                await sync.sync()
                                Haptics.success()
                            }
                        }
                        .disabled(overview.pending == 0)
                    }
                    if let last = sync.lastRun {
                        LabeledContent("上次同步", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let message = sync.lastMessage {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("課堂")
                } footer: {
                    Text("同步過而且內容沒變的課不會重傳；同一堂課再送一次只會更新，不會多一筆。單堂可以在課堂頁最下面同步。")
                }
                .listRowBackground(Theme.card)
            }
        }
        .themedList()
        .navigationTitle("AI Hub 同步")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func test() async {
        testing = true
        defer { testing = false }
        let result = await sync.testConnection()
        testResult = result
        if result.ok { Haptics.success() } else { Haptics.error() }
    }
}

/// 課堂頁最下面：這堂課在 AI Hub 的同步狀態，可以單獨同步／重試。
struct AIHubLectureSyncRow: View {
    let lecture: Lecture
    @Environment(AppSettings.self) private var settings
    @State private var working = false
    private var sync: AIHubSync { .shared }

    var body: some View {
        if settings.canAIHubSync {
            let state = sync.state(for: lecture)
            if state != .notReady {
                HStack(spacing: 10) {
                    Image(systemName: symbol(state))
                        .foregroundStyle(isFailure(state) ? Color.orange : Color.secondary)
                        .accessibilityHidden(true)
                    Text(text(state))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if working {
                        ProgressView()
                    } else {
                        Button(buttonTitle(state)) { Task { await run() } }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                            .disabled(sync.isRunning)
                    }
                }
                .padding(.horizontal, 4)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func run() async {
        working = true
        defer { working = false }
        await sync.sync(only: [lecture.id])
        if case .synced = sync.state(for: lecture) { Haptics.success() } else { Haptics.error() }
    }

    private func isFailure(_ state: AIHubSync.LectureState) -> Bool {
        if case .failed = state { return true }
        return false
    }

    private func symbol(_ state: AIHubSync.LectureState) -> String {
        switch state {
        case .synced: "checkmark.icloud"
        case .failed: "exclamationmark.icloud"
        default: "icloud.and.arrow.up"
        }
    }

    private func text(_ state: AIHubSync.LectureState) -> String {
        switch state {
        case .synced(let date): "已同步到 AI Hub・\(date.formatted(date: .abbreviated, time: .shortened))"
        case .failed(let error): "同步到 AI Hub 失敗：\(error)"
        case .pending: "還沒同步到 AI Hub（或內容有更新）"
        case .notReady: ""
        }
    }

    private func buttonTitle(_ state: AIHubSync.LectureState) -> String {
        switch state {
        case .synced: "重新同步"
        case .failed: "重試"
        default: "同步"
        }
    }
}
