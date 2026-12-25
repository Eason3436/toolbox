import LocalAuthentication
import SwiftUI

/// Face ID 鎖定。鎖定畫面放在自己的 UIWindow，疊在 sheet、alert 上面：
/// 放在 RootView 的 overlay 會被已經打開的 sheet 蓋過去，沒解鎖也能繼續操作（例如開著設定頁離開再回來）。
@MainActor
@Observable
final class AppLock {
    static let shared = AppLock()
    static let enabledKey = "lockEnabled"

    private(set) var isLocked: Bool
    private(set) var errorText: String?

    /// 每次鎖定加一：鎖定前發出的驗證，結果晚到也不能解開新的鎖定
    @ObservationIgnored private(set) var lockID = 0
    /// 每次鎖定只自動跳一次 Face ID，取消後要自己按按鈕（取消也會讓 App 變回 active，不然會一直跳）
    @ObservationIgnored private var shouldPrompt = true
    @ObservationIgnored private(set) var window: UIWindow?
    @ObservationIgnored private weak var previousKeyWindow: UIWindow?

    init() {
        isLocked = UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    /// App 進背景時呼叫
    func lockIfEnabled() {
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
        lockID += 1
        shouldPrompt = true
        errorText = nil
        isLocked = true
        showWindow()
    }

    /// App 變成 active 時呼叫：蓋上鎖定畫面，自動驗證一次
    func activate() {
        guard isLocked else { return }
        showWindow()
        guard shouldPrompt else { return }
        shouldPrompt = false
        Task { await authenticate() }
    }

    func authenticate() async {
        let id = lockID
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            // 手機沒有設密碼，沒有東西可以驗證：擋著只會讓使用者永遠進不去
            finish(id: id, error: nil)
            return
        }
        do {
            try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解鎖記帳")
            finish(id: id, error: nil)
        } catch {
            finish(id: id, error: error)
        }
    }

    /// 驗證結果。error 是 nil 代表通過
    func finish(id: Int, error: Error?) {
        guard id == lockID, isLocked else { return }
        if let error {
            errorText = error.localizedDescription
        } else {
            errorText = nil
            isLocked = false
            hideWindow()
        }
    }

    private func showWindow() {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        previousKeyWindow = scene.keyWindow
        previousKeyWindow?.endEditing(true)

        let host = UIHostingController(rootView: LockView(lock: self))
        // VoiceOver 也不能讀到下面的內容
        host.view.accessibilityViewIsModal = true
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
    }

    private func hideWindow() {
        guard let window else { return }
        self.window = nil
        previousKeyWindow?.makeKey()
        UIView.animate(withDuration: 0.25) {
            window.alpha = 0
        } completion: { _ in
            window.isHidden = true
        }
    }
}

/// Face ID 鎖定畫面。底色不透明，看不到後面的金額
struct LockView: View {
    let lock: AppLock
    @AppStorage(Theme.key) private var themeRaw = "rose"

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "lock.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("記帳已鎖定").font(.title2.weight(.semibold))
                Button {
                    Task { await lock.authenticate() }
                } label: {
                    Label("用 Face ID 解鎖", systemImage: "faceid")
                        .padding(.horizontal, 10).padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                if let errorText = lock.errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding()
        }
        .tint(Theme.color(for: themeRaw))
    }
}
