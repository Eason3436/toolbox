import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(SyncEngine.self) private var sync
    @Environment(SearchService.self) private var search
    @Environment(SummaryService.self) private var summaries
    @AppStorage(SettingsKeys.appearance) private var appearance = AppearanceMode.system.rawValue
    @AppStorage(SettingsKeys.haptics) private var haptics = true
    @AppStorage(SettingsKeys.displayName) private var displayName = ""
    @AppStorage(IntelligenceService.summaryEnabledKey) private var summaryEnabled = true
    @AppStorage(SpotlightIndex.enabledKey) private var spotlightEnabled = true
    @State private var confirmDisconnect = false
    @State private var confirmClear = false
    @State private var imageBytes = 0
    @State private var summaryCount = 0

    var body: some View {
        Form {
            notionSection

            Section("首頁") {
                TextField("稱呼（例如名字，留空就只顯示問候）", text: $displayName)
            }

            Section("外觀") {
                Picker("外觀", selection: $appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Toggle("觸覺回饋", isOn: $haptics)
            }

            Section {
                LabeledContent("狀態", value: IntelligenceService.systemAvailability.isAvailable ? "可使用" : "無法使用")
                if !IntelligenceService.systemAvailability.isAvailable {
                    Text(IntelligenceService.systemAvailability.message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Toggle("筆記摘要", isOn: $summaryEnabled)
                Button("清除 AI 摘要快取（\(summaryCount) 份）", role: .destructive) {
                    summaries.clearCache()
                    summaryCount = summaries.cacheCount
                }
                .disabled(summaryCount == 0)
            } header: {
                Text("Apple Intelligence")
            } footer: {
                Text("摘要在 iPhone 上用 Apple 的裝置端模型生成，筆記不會傳到雲端或第三方 AI。摘要只存在本機，不會寫回 Notion。可以在頁面的 ⋯ 選單把敏感頁面排除在 AI 與搜尋之外。")
            }

            Section {
                Toggle("在系統搜尋顯示", isOn: $spotlightEnabled)
                LabeledContent("已索引", value: "\(search.indexedCount) 個頁面")
                Button("重建搜尋索引") { Task { await sync.rebuildIndex() } }
            } header: {
                Text("搜尋")
            } footer: {
                Text("開啟後，iPhone 的 Spotlight 也找得到筆記，App 內也能用意思相近的語意搜尋。關閉時只用 App 自己的全文索引。排除的頁面兩邊都不會出現。")
            }

            Section {
                LabeledContent("圖片快取", value: imageBytes.formatted(.byteCount(style: .file)))
                Button("清除本機快取", role: .destructive) { confirmClear = true }
            } header: {
                Text("儲存空間")
            } footer: {
                Text("清除後頁面、圖片、搜尋索引和 AI 摘要都會刪掉，下次同步會重新下載。Notion 上的資料不受影響。")
            }

            Section("關於") {
                LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                NavigationLink("更新日誌") { ChangelogView() }
            }
        }
        .navigationTitle("設定")
        .task {
            imageBytes = await ImageCache.shared.diskSize()
            summaryCount = summaries.cacheCount
        }
        .onChange(of: spotlightEnabled) { _, enabled in
            Task {
                if enabled { await sync.rebuildIndex() } else { await SpotlightIndex.removeAll() }
            }
        }
        .confirmationDialog("清除本機快取？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                Task {
                    await sync.clearCache()
                    await ImageCache.shared.clear()
                    imageBytes = 0
                    summaryCount = 0
                    sync.sync(full: true)
                }
            }
        } message: {
            Text("Notion 上的資料不會被刪除。")
        }
        .confirmationDialog("中斷與 Notion 的連線？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("中斷連線", role: .destructive) {
                Task {
                    await sync.disconnect()
                    await ImageCache.shared.clear()
                    imageBytes = 0
                    summaryCount = 0
                }
            }
        } message: {
            Text("會刪掉金鑰和這台 iPhone 上的所有快取。Notion 上的資料不會被刪除。")
        }
    }

    @ViewBuilder
    private var notionSection: some View {
        Section {
            if sync.isConnected {
                LabeledContent("工作區", value: sync.workspaceName ?? "已連接")
                LabeledContent("上次同步", value: sync.lastSyncedAt?.formatted(.relative(presentation: .named)) ?? "尚未同步")
                if case .failed(let message) = sync.phase {
                    Text(message).font(.footnote).foregroundStyle(.red)
                }
                Button("立即同步") { sync.sync(full: false) }
                Button("完整重新同步") { sync.sync(full: true) }
                Button("中斷連線", role: .destructive) { confirmDisconnect = true }
            } else {
                NavigationLink {
                    ConnectNotionView()
                } label: {
                    Label("連接 Notion", systemImage: "link")
                }
            }
        } header: {
            Text("Notion")
        } footer: {
            if sync.isConnected {
                Text("App 只讀得到你分享給整合的頁面。回到 App、下拉重新整理或打開頁面時會同步，不保證在背景即時更新。")
            }
        }
    }
}

/// 連接 Notion：貼上 Internal Integration Token，檢查可用才存進鑰匙圈
struct ConnectNotionView: View {
    @Environment(SyncEngine.self) private var sync
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var connecting = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                SecureField("ntn_…", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.password)
            } header: {
                Text("Internal Integration Token")
            } footer: {
                if let error { Text(error).foregroundStyle(.red) }
            }

            Section {
                Button {
                    Task { await connect() }
                } label: {
                    HStack {
                        Text("連接")
                        if connecting {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty || connecting)
            }

            Section("怎麼拿到金鑰") {
                Step(number: 1, text: "在電腦開啟 notion.so/profile/integrations，新增一個 Internal 整合。")
                Step(number: 2, text: "權限勾選「讀取內容」。之後要在 App 裡編輯時再加「更新內容」「插入內容」。")
                Step(number: 3, text: "複製 Internal Integration Secret，貼到上面。")
                Step(number: 4, text: "在 Notion 打開要看的頁面，從 ⋯ › 連線 加入這個整合。子頁面會一起分享。")
            }

            Section {
                Text("金鑰只存在這台 iPhone 的鑰匙圈，不會上傳或寫進紀錄。App 不會修改 Notion 上的資料（這一版只讀）。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("連接 Notion")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func connect() async {
        connecting = true
        defer { connecting = false }
        do {
            try await sync.connect(token: token)
            dismiss()
        } catch {
            self.error = (error as? NotionError)?.localizedDescription ?? error.localizedDescription
        }
    }
}

private struct Step: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
            Text(text).font(.subheadline)
        }
    }
}
