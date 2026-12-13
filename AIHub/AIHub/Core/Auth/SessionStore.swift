import Foundation
import Observation
import HubKit

/// 畫面用的登入狀態。token 只在 SessionManager（actor）與 Keychain 裡，這裡只有帳號摘要。
@MainActor
@Observable
final class SessionStore {
    enum Phase: Equatable {
        case restoring
        case signedOut(SignedOutReason?)
        case signedIn(AccountSummary)
    }

    enum SignedOutReason: Equatable {
        case userInitiated
        /// 登入逾期（refresh token 失效，或刷新後伺服器仍回 401）。
        case expired
        /// 使用者在 403 畫面按了「重新登入」。
        case reauthenticate
    }

    private(set) var phase: Phase = .restoring
    private(set) var isSigningIn = false
    private(set) var signInError: AuthError?
    /// 逾期或要求重新登入時，登入頁的 email 先帶好（只在記憶體，自己登出時清掉）。
    private(set) var rememberedEmail: String?

    private let manager: SessionManager
    let canSignIn: Bool
    /// 登出（自己登出或過期）時清除資料、路由。
    @ObservationIgnored var onSignedOut: (@MainActor () -> Void)?

    init(manager: SessionManager, canSignIn: Bool) {
        self.manager = manager
        self.canSignIn = canSignIn
    }

    var account: AccountSummary? {
        if case .signedIn(let account) = phase { return account }
        return nil
    }

    func restore() async {
        guard phase == .restoring else { return }
        switch await manager.restore() {
        case .restored(let account):
            phase = .signedIn(account)
        case .expired:
            phase = .signedOut(.expired)
        case .signedOut:
            phase = .signedOut(nil)
        }
    }

    func signIn(email: String, password: String) async {
        guard !isSigningIn else { return }
        isSigningIn = true
        signInError = nil
        defer { isSigningIn = false }
        do {
            let account = try await manager.signIn(email: email, password: password)
            rememberedEmail = nil
            phase = .signedIn(account)
        } catch {
            signInError = error
        }
    }

    func clearError() {
        signInError = nil
    }

    func signOut() async {
        rememberedEmail = nil
        onSignedOut?()
        phase = .signedOut(.userInitiated)
        await manager.signOut()
    }

    /// API 回報登入失效：清除 session 與畫面資料，回登入頁並說明原因。
    func sessionDidExpire() async {
        await leave(reason: .expired)
    }

    /// 403 時使用者選擇重新登入：一樣清除 session，email 先帶好。
    func signInAgain() async {
        await leave(reason: .reauthenticate)
    }

    private func leave(reason: SignedOutReason) async {
        guard case .signedIn(let account) = phase else { return }
        rememberedEmail = account.email
        onSignedOut?()
        phase = .signedOut(reason)
        await manager.signOut()
    }
}
