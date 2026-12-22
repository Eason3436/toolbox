import SwiftUI

/// 設定 → Supabase：連線、選要上傳哪些欄位、預覽、清空／中斷
struct CloudSyncSettingsView: View {
    @State private var privacy = CloudPrivacy.load()
    @State private var connected = LedgerCloud.isConnected
    @State private var urlText = ""
    @State private var keyText = ""
    @State private var working = false
    @State private var status: String? = LedgerCloud.lastResult
    @State private var errorText: String?
    @State private var confirmDisconnect = false
    @State private var confirmReupload = false
    @State private var privacyChanged = false
    @State private var deviceCode: String?
    @State private var codeCopied = false

    var body: some View {
        Form {
            if connected {
                Section {
                    LabeledContent {
                        Text(LedgerCloud.projectHost ?? "")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } label: {
                        SettingsRowLabel("專案", "server.rack")
                    }
                    Button {
                        Task { await sync { await LedgerCloud.run(force: true) } }
                    } label: {
                        SettingsRowLabel("立即同步", "arrow.triangle.2.circlepath")
                    }
                    .disabled(working)
                    statusRow
                } header: {
                    SettingsHeader("連線")
                } footer: {
                    Text("打開 App 時自動上傳新增或修改的交易，刪掉的也會從雲端刪掉。")
                }
                .settingsRow()
            } else {
                Section {
                    TextField("https://xxxx.supabase.co", text: $urlText)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Publishable key", text: $keyText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task { await connect() }
                    } label: {
                        SettingsRowLabel("連線", "link")
                    }
                    .disabled(working || urlText.isEmpty || keyText.isEmpty)
                    statusRow
                } header: {
                    SettingsHeader("連線")
                } footer: {
                    Text("這組 key 只能把資料送上去，讀不到任何資料；網址和 key 存在 iPhone 鑰匙圈。")
                }
                .settingsRow()

                Section {
                    if let deviceCode {
                        Text(deviceCode)
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .accessibilityLabel("登記碼")
                            .accessibilityValue(deviceCode)
                        Button {
                            UIPasteboard.general.string = deviceCode
                            codeCopied = true
                        } label: {
                            SettingsRowLabel(codeCopied ? "已複製登記碼" : "複製登記碼", codeCopied ? "checkmark" : "doc.on.doc")
                        }
                    } else {
                        Text(CloudSyncError.keychain.localizedDescription)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    SettingsHeader("這支手機的登記碼")
                } footer: {
                    Text("第一次連線前，要由專案管理員登記這組登記碼。每支手機的登記碼固定不變，也不能用來登入。")
                }
                .settingsRow()
            }

            Section {
                Picker(selection: $privacy.precision) {
                    ForEach(CloudDatePrecision.allCases) { Text($0.label).tag($0) }
                } label: {
                    SettingsRowLabel("日期精確到", "calendar")
                }
                .tint(Color.secondary)
                Toggle(isOn: $privacy.daypart) { SettingsRowLabel("時段", "sun.horizon") }
                Toggle(isOn: $privacy.merchant) { SettingsRowLabel("商家名稱", "storefront") }
                Toggle(isOn: $privacy.accountName) { SettingsRowLabel("帳戶與付款方式", "creditcard") }
                Toggle(isOn: $privacy.note) { SettingsRowLabel("備註", "note.text") }
                Toggle(isOn: $privacy.items) { SettingsRowLabel("發票品項", "list.bullet.rectangle") }
                Picker(selection: $privacy.range) {
                    ForEach(CloudRange.allCases) { Text($0.label).tag($0) }
                } label: {
                    SettingsRowLabel("範圍", "clock.arrow.circlepath")
                }
                .tint(Color.secondary)
            } header: {
                SettingsHeader("上傳哪些資料")
            } footer: {
                Text("時段只分早上、下午、晚上、深夜。不會上傳：幾點幾分、位置與分店地址、通知原文、卡號、帳戶餘額。雲端的交易 ID 經過雜湊，對不回手機裡的紀錄。關掉的欄位，下次同步時雲端也會一起清掉。")
            }
            .settingsRow()

            Section {
                if let row = LedgerCloud.previewRow(privacy: privacy) {
                    ForEach(CloudPreview.fields(row), id: \.label) { field in
                        LabeledContent(field.label) {
                            Text(field.value ?? "不上傳")
                                .foregroundStyle(field.value == nil ? .tertiary : .secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                } else {
                    Text("還沒有交易").foregroundStyle(.secondary)
                }
            } header: {
                SettingsHeader("最近一筆會這樣上傳")
            }
            .settingsRow()

            if connected {
                Section {
                    Button {
                        confirmReupload = true
                    } label: {
                        SettingsRowLabel("清空雲端並重新上傳", "arrow.clockwise.icloud")
                    }
                    .disabled(working)
                    Button(role: .destructive) {
                        confirmDisconnect = true
                    } label: {
                        Text("中斷連線並刪除雲端資料")
                    }
                    .disabled(working)
                }
                .settingsRow()
            }
        }
        .settingsStyle()
        .navigationTitle("Supabase")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !connected else { return }
            loadConnectionForm()
        }
        .onChange(of: privacy) { _, value in
            value.save()
            privacyChanged = true
        }
        .onDisappear {
            // 改了欄位就在離開時重傳一次（不在每次切換時就送）
            guard privacyChanged, connected else { return }
            privacyChanged = false
            Task { await LedgerCloud.run(force: true) }
        }
        .confirmationDialog("清空雲端並重新上傳？", isPresented: $confirmReupload, titleVisibility: .visible) {
            Button("清空並重新上傳") {
                Task { await sync { await LedgerCloud.reupload() } }
            }
        } message: {
            Text("雲端的交易會先全部刪掉，再照目前的設定從這支手機重傳。")
        }
        .confirmationDialog("中斷連線？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("刪除雲端資料並中斷", role: .destructive) {
                Task { await disconnect() }
            }
        } message: {
            Text("雲端的記帳資料會全部刪除，這個動作無法復原。手機裡的資料不受影響。")
        }
        .sensoryFeedback(.success, trigger: connected) { !$0 && $1 }
        .sensoryFeedback(.success, trigger: codeCopied) { !$0 && $1 }
    }

    /// 帶出登記碼，和上次填過、還在等登記的網址與 key
    private func loadConnectionForm() {
        deviceCode = try? LedgerCloud.deviceCode()
        let draft = LedgerCloud.draft
        if urlText.isEmpty { urlText = draft.url }
        if keyText.isEmpty { keyText = draft.apiKey }
    }

    @ViewBuilder
    private var statusRow: some View {
        if working {
            HStack(spacing: 8) {
                ProgressView()
                Text("處理中…").foregroundStyle(.secondary)
            }
            .font(.footnote)
        } else if let errorText {
            Text(errorText).font(.footnote).foregroundStyle(.red)
        } else if let status {
            Text(status + (LedgerCloud.lastSync.map { "・" + $0.formatted(.relative(presentation: .named)) } ?? ""))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func sync(_ action: () async -> String?) async {
        working = true
        errorText = nil
        status = await action() ?? status
        working = false
    }

    private func connect() async {
        working = true
        errorText = nil
        do {
            try await LedgerCloud.connect(url: urlText, apiKey: keyText)
            connected = true
            keyText = ""
            status = await LedgerCloud.run(force: true)
        } catch {
            errorText = error.localizedDescription
        }
        working = false
    }

    private func disconnect() async {
        working = true
        errorText = nil
        do {
            let cloudDeleted = try await LedgerCloud.disconnect()
            connected = false
            codeCopied = false
            status = cloudDeleted ? nil : "已在手機上中斷。雲端不接受這支手機的登記，所以雲端資料沒有刪除。"
            loadConnectionForm()
        } catch {
            errorText = "刪除失敗：\(error.localizedDescription)"
        }
        working = false
    }
}

/// 預覽列：欄位名稱換成中文、值轉成文字（nil = 不上傳）
enum CloudPreview {
    struct Field {
        let label: String
        let value: String?
    }

    private static let order: [(String, String)] = [
        ("kind", "類型"), ("amount", "金額"), ("currency", "幣別"),
        ("day", "日期"), ("week", "週（星期一）"), ("month", "月份"), ("daypart", "時段"),
        ("category", "分類"), ("subcategory", "子分類"), ("merchant", "商家"),
        ("account_type", "帳戶類型"), ("account", "帳戶"), ("to_account", "轉入帳戶"), ("pay_method", "付款方式"),
        ("recurring", "帳單／訂閱"), ("exclude_from_budget", "不計入預算"),
        ("note", "備註"), ("items", "發票品項"),
    ]

    static func fields(_ row: [String: Any]) -> [Field] {
        order.map { key, label in Field(label: label, value: text(row[key], key: key)) }
    }

    private static func text(_ value: Any?, key: String) -> String? {
        switch value {
        case nil, is NSNull:
            return nil
        case let b as Bool:
            return b ? "是" : "否"
        case let s as String where key == "kind":
            return EntryKind(rawValue: s)?.label ?? s
        case let s as String:
            return s
        case let d as Double:
            return d.formatted()
        case let items as [[String: Any]]:
            return items.compactMap { $0["name"] as? String }.joined(separator: "、")
        default:
            return value.map { "\($0)" }
        }
    }
}
