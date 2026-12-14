import SwiftUI
import HubKit

/// 輸入 AI Hub 的 Supabase 專案網址和 publishable key。
/// 先連到專案確認（只讀 Auth 的公開設定，不登入、不讀資料），成功才存進 Keychain。
/// 存好後 App 會用新設定重建整個畫面，這個畫面跟著關掉。
struct BackendSetupView: View {
    @Environment(BackendSettings.self) private var backend
    @Environment(\.backendProbe) private var probe
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var keyText = ""
    @State private var isChecking = false
    @State private var message: Message?
    @State private var confirmingClear = false
    @FocusState private var focusedField: Field?

    private enum Field { case url, key }

    private struct Message: Equatable {
        var text: String
        var isError: Bool
    }

    private var canCheck: Bool {
        !isChecking
            && !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://xxxx.supabase.co", text: $urlText)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focusedField, equals: .url)
                        .onSubmit { focusedField = .key }
                        .accessibilityLabel("專案網址")
                        .accessibilityIdentifier("backendURLField")
                } header: {
                    Text("專案網址")
                } footer: {
                    Text("AI Hub 那個 Supabase 專案的 Project URL。也可以直接貼後台專案頁的網址。")
                }

                Section {
                    TextField("sb_publishable_…", text: $keyText, axis: .vertical)
                        .font(.body.monospaced())
                        .lineLimit(1...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .key)
                        .accessibilityLabel("Publishable key")
                        .accessibilityIdentifier("backendKeyField")
                } header: {
                    Text("Publishable key")
                } footer: {
                    Text("在後台 Project Settings → API Keys。只能用 publishable key（或舊的 anon key），不要用 secret 或 service_role key。")
                }

                if let message {
                    Section {
                        Label(message.text, systemImage: message.isError ? "exclamationmark.circle" : "checkmark.circle")
                            .foregroundStyle(message.isError ? Color.red : Color.green)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("backendMessage")
                    }
                }

                Section {
                    Button(action: submit) {
                        HStack {
                            Text(isChecking ? "正在檢查…" : "檢查並儲存")
                            Spacer()
                            if isChecking {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(!canCheck)
                    .accessibilityIdentifier("backendSaveButton")
                } footer: {
                    Text("會先連到這個專案，確認網址和 key 對得上、有開 email＋密碼登入；不會登入，也不讀任何資料。成功才存在這台 iPhone 的鑰匙圈。")
                }

                if backend.stored != nil {
                    Section {
                        Button("清除 App 裡的設定", role: .destructive) {
                            confirmingClear = true
                        }
                    } footer: {
                        Text(backend.bundled.isAuthConfigured ? "清除後改用這個版本內建的設定。" : "清除後要重新輸入才能登入。")
                    }
                }
            }
            .navigationTitle("後端設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", role: .cancel) { dismiss() }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .animation(.smooth(duration: 0.2), value: message)
            .sensoryFeedback(.error, trigger: message) { _, new in new?.isError == true }
            .confirmationDialog("清除後端設定？", isPresented: $confirmingClear, titleVisibility: .visible) {
                Button("清除", role: .destructive) {
                    backend.clear()
                }
            } message: {
                Text("只會刪掉這台 iPhone 上存的專案網址和 key，不會動到後端。")
            }
            .onAppear(perform: prefill)
            .onChange(of: urlText) { message = nil }
            .onChange(of: keyText) { message = nil }
        }
    }

    private func prefill() {
        guard urlText.isEmpty, keyText.isEmpty, let stored = backend.stored else { return }
        urlText = "https://\(stored.host)"
        keyText = stored.publishableKey
    }

    private func submit() {
        guard canCheck else { return }
        focusedField = nil
        Task { await check() }
    }

    private func check() async {
        let input: BackendInput
        do {
            input = try BackendInput.parse(url: urlText, key: keyText)
        } catch {
            message = Message(text: error.message, isError: true)
            return
        }
        guard let probe else {
            message = Message(text: "這個畫面沒有連線元件，無法檢查。", isError: true)
            return
        }

        isChecking = true
        let result = await probe.check(input)
        isChecking = false

        switch result {
        case .ok(let settings) where settings.emailEnabled:
            do {
                try backend.save(input)
            } catch {
                message = Message(text: "存不進鑰匙圈，請再試一次。", isError: true)
            }
        case .ok(let settings):
            // 沒開 email 登入：存了也登入不了，先不存，告訴使用者專案實際開了哪些登入方式。
            let others = settings.otherProviders.isEmpty ? "沒有其他登入方式" : "開了：\(settings.otherProviders.joined(separator: "、"))"
            message = Message(text: "連線成功，但這個專案沒有開 email＋密碼登入（\(others)）。App 目前只支援 email＋密碼，所以先不儲存。", isError: true)
        default:
            message = Message(text: result.message, isError: true)
        }
    }
}
