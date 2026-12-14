import XCTest
@testable import HandHelperNative

final class PortalLoadFailureTests: XCTestCase {
    func testRedirectTimeoutShowsOnlyFailingHostAndCode() throws {
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [
            NSURLErrorFailingURLStringErrorKey: "https://login.example.org/auth?ticket=private",
            NSLocalizedDescriptionKey: "private"
        ])
        let detail = try XCTUnwrap(PortalLoadFailure.describe(error,
            fallback: URL(string: "https://portal.example.org"), committed: false))
        XCTAssertTrue(detail.contains("login.example.org"))
        XCTAssertTrue(detail.contains("-1001"))
        XCTAssertFalse(detail.contains("private"))
        XCTAssertFalse(detail.contains("/auth"))
    }

    func testCancelledRedirectDoesNotInterruptLogin() {
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
        XCTAssertNil(PortalLoadFailure.describe(error, fallback: nil, committed: false))
    }
}
