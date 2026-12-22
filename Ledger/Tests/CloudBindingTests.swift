import XCTest
@testable import Ledger

/// 首次綁定：登記碼要跟資料庫算的一樣，沒登記和登記別支要分得開
final class CloudBindingTests: XCTestCase {
    /// 期望值是 PostgreSQL 的 encode(digest(repeat('ab', 32), 'sha256'), 'hex')
    func testDeviceCodeMatchesDatabaseHash() {
        let token = String(repeating: "ab", count: 32)
        let code = CloudBinding.deviceCode(token: token)
        XCTAssertEqual(code, "271a413bd339c5709fdceaec41f14f11e9fbfb5042d72d331c65f32b284cd09a")
        XCTAssertFalse(code.contains(token))
    }

    func testClaimAcceptsOnlyTrue() {
        XCTAssertTrue(CloudBinding.isAccepted(Data("true".utf8)))
        XCTAssertTrue(CloudBinding.isAccepted(Data(" true\n".utf8)))
        for body in ["false", "null", "", "\"true\"", "{}"] {
            XCTAssertFalse(CloudBinding.isAccepted(Data(body.utf8)), body)
        }
    }

    func testStatusSeparatesUnregisteredFromOtherPhone() {
        XCTAssertEqual(CloudBinding(status: Data("\"unregistered\"".utf8)), .unregistered)
        XCTAssertEqual(CloudBinding(status: Data("\"other\"".utf8)), .otherPhone)
    }

    func testOldBackendOrUnknownStatusDoesNotGuess() {
        XCTAssertEqual(CloudBinding(status: nil), .notAccepted)
        XCTAssertEqual(CloudBinding(status: Data("null".utf8)), .notAccepted)
        XCTAssertEqual(CloudBinding(status: Data("\"new-state\"".utf8)), .notAccepted)
        // claim 沒過時，狀態說 bound 也不能當成已綁定
        XCTAssertEqual(CloudBinding(status: Data("\"bound\"".utf8)), .notAccepted)
    }
}
