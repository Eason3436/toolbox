import SwiftUI
import HubKit

/// 登入頁：只用已存在的個人帳號登入。不提供註冊、重設密碼或新的登入方式。
struct LoginView: View {
    let reason: SessionStore.SignedOutReason?

    @Environment(SessionStore.self) private var session
    @Environment(\.hubConfiguration) private var configuration
    @Environment(\.isUsingFixtures) private var isUsingFixtures
    @Environment(BackendSettings.self) private var backend
    @State private var email = ""
    @State private var showingBackendSetup = false
    @State private var password = ""
    @FocusState private var focusedField: Field?

    private enum Field { case email, password }

    private var canSubmit: Bool {
        session.canSignIn && !session.isSigningIn && email.contains("@") && !password.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(spacing: HubSpacing.l) {
                header
                    .padding(.top, HubSpacing.l * 2)

                if !session.canSignIn {
                    notConfiguredNotice
                } else if reason == .expired {
                    HubStaleBanner(title: "登入已逾期", detail: "為了保護資料，已清除這台 iPhone 上的登入狀態與暫存資料。請重新登入。", systemImage: "person.crop.circle.badge.exclamationmark")
                        .accessibilityIdentifier("expiredBanner")
                } else if reason == .reauthenticate {
                    HubStaleBanner(title: "請重新登入", detail: "伺服器拒絕了目前的登入。重新登入後會再讀取一次資料。", systemImage: "person.crop.circle.badge.questionmark")
                }

                form

                if let error = session.signInError {
                    Label(error.message, systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                        .accessibilityAddTraits(.isStaticText)
                        .accessibilityIdentifier("signInError")
                }

                signInButton

                Text("使用已存在的個人帳號登入。這個 App 不提供註冊或重設密碼。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if session.canSignIn, let host = configuration.projectURL?.host() {
                    Button {
                        showingBackendSetup = true
                    } label: {
                        Label(host, systemImage: "server.rack")
                            .font(.footnote)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .buttonStyle(.borderless)
                    .tint(.secondary)
                    .accessibilityLabel("後端設定：\(host)")
                    .accessibilityIdentifier("openBackendSetup")
                }

                if isUsingFixtures {
                    Text("UI 測試：虛構資料，不會連線")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, HubSpacing.l)
            .padding(.bottom, HubSpacing.l)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.hubBackground)
        .hubAnimation(value: session.signInError)
        .sensoryFeedback(.error, trigger: session.signInError) { _, new in new != nil }
        .sheet(isPresented: $showingBackendSetup) {
            BackendSetupView()
        }
        .onChange(of: email) { session.clearError() }
        .onChange(of: password) { session.clearError() }
        .onAppear {
            if email.isEmpty, let remembered = session.rememberedEmail {
                email = remembered
            }
        }
    }

    private var header: some View {
        VStack(spacing: HubSpacing.s) {
            HubLogoMark(size: 88)
            Text("AI Hub")
                .font(.largeTitle.bold())
            Text("One AI, Multiple Engines")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var notConfiguredNotice: some View {
        VStack(alignment: .leading, spacing: HubSpacing.s) {
            Label("還沒設定 AI Hub 後端", systemImage: "server.rack")
                .font(.subheadline.weight(.semibold))
            Text(configuration.looksLikeSecretKey
                 ? "這個版本內建的是管理用的 secret key，App 拒絕使用。請在下面重新輸入 publishable key。"
                 : "輸入 AI Hub 那個 Supabase 專案的網址和 publishable key 就能登入。這兩個都不是密碼，只存在這台 iPhone。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showingBackendSetup = true
            } label: {
                Text("輸入後端設定")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 24)
            }
            .buttonStyle(.glassProminent)
            .padding(.top, HubSpacing.xs)
            .accessibilityIdentifier("openBackendSetup")
        }
        .hubCard()
    }

    private var form: some View {
        VStack(spacing: 0) {
            TextField("Email", text: $email)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($focusedField, equals: .email)
                .onSubmit { focusedField = .password }
                .padding(.vertical, HubSpacing.s)
                .accessibilityIdentifier("emailField")
            Divider()
            SecureField("密碼", text: $password)
                .textContentType(.password)
                .submitLabel(.go)
                .focused($focusedField, equals: .password)
                .onSubmit(submit)
                .padding(.vertical, HubSpacing.s)
                .accessibilityIdentifier("passwordField")
        }
        .padding(.horizontal, HubSpacing.m)
        .background(Color.hubCard, in: RoundedRectangle(cornerRadius: HubRadius.card, style: .continuous))
        .disabled(!session.canSignIn || session.isSigningIn)
    }

    private var signInButton: some View {
        Button(action: submit) {
            ZStack {
                Text("登入").opacity(session.isSigningIn ? 0 : 1)
                if session.isSigningIn {
                    ProgressView()
                        .accessibilityLabel("正在登入")
                }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .disabled(!canSubmit)
        .accessibilityIdentifier("signInButton")
    }

    private func submit() {
        guard canSubmit else { return }
        focusedField = nil
        Task { await session.signIn(email: email, password: password) }
    }
}
