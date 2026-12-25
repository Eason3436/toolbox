import UIKit
import XCTest
@testable import Ledger

/// 鎖定畫面要蓋住已經打開的 sheet（放在 RootView 的 overlay 蓋不住）
@MainActor
final class AppLockTests: XCTestCase {
    private var savedSetting: Any?

    override func setUp() async throws {
        savedSetting = UserDefaults.standard.object(forKey: AppLock.enabledKey)
        UserDefaults.standard.set(true, forKey: AppLock.enabledKey)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(savedSetting, forKey: AppLock.enabledKey)
    }

    func testLockWindowCoversPresentedSheet() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let appWindow = try XCTUnwrap(scene.keyWindow)
        let sheet = UIViewController()
        appWindow.rootViewController?.present(sheet, animated: false)
        defer { sheet.dismiss(animated: false) }

        let lock = AppLock()
        lock.lockIfEnabled()
        let lockWindow = try XCTUnwrap(lock.window)
        XCTAssertTrue(lock.isLocked)
        XCTAssertGreaterThan(lockWindow.windowLevel.rawValue, UIWindow.Level.alert.rawValue)
        XCTAssertEqual(lockWindow.frame, appWindow.frame)
        XCTAssertFalse(lockWindow.isHidden)
        XCTAssertTrue(lockWindow.isKeyWindow)

        lock.finish(id: lock.lockID, error: nil)
        XCTAssertFalse(lock.isLocked)
        XCTAssertNil(lock.window)
    }

    func testFailedAuthenticationStaysLocked() {
        let lock = AppLock()
        lock.lockIfEnabled()
        lock.finish(id: lock.lockID, error: CocoaError(.userCancelled))
        XCTAssertTrue(lock.isLocked)
        XCTAssertNotNil(lock.errorText)
        lock.finish(id: lock.lockID, error: nil)
    }

    /// 上一次的驗證結果晚到，不能解開新的鎖定
    func testLateResultCannotUnlockNewLock() {
        let lock = AppLock()
        lock.lockIfEnabled()
        let old = lock.lockID
        lock.lockIfEnabled()
        lock.finish(id: old, error: nil)
        XCTAssertTrue(lock.isLocked)
        lock.finish(id: lock.lockID, error: nil)
    }

    func testDoesNotLockWhenDisabled() {
        UserDefaults.standard.set(false, forKey: AppLock.enabledKey)
        let lock = AppLock()
        lock.lockIfEnabled()
        XCTAssertFalse(lock.isLocked)
        XCTAssertNil(lock.window)
    }
}
