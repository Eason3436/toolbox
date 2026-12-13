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
        case expired
    }

    private(set) var phase: Phase = .restoring
    private(set) var isSigningIn = false
    private(set) var signInError: AuthError?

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
            phase = .signedIn(account)
        } catch {
            signInError = error
        }
    }

    func clearError() {
        signInError = nil
    }

    func signOut() async {
        onSignedOut?()
        phase = .signedOut(.userInitiated)
        await manager.signOut()
    }

    /// API 回報登入失效：清除 session，回登入頁並說明原因。
    func sessionDidExpire() async {
        guard case .signedIn = phase else { return }
        onSignedOut?()
        phase = .signedOut(.expired)
        await manager.signOut()
    }
}
