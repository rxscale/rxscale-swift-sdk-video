import XCTest
@testable import RxScaleVideo

/// The pre-join screen judges the join token by its own `exp`, read on the device. It refuses a
/// token with less than 30 seconds left: connecting takes a few seconds, and the device clock may
/// be a little ahead of or behind the video server's. The margin is the same 30 seconds the SDK
/// uses to replace a booking token before it expires.
final class TokenExpiryTests: XCTestCase {
    func testTokenWithMoreThanThirtySecondsLeftStarts() {
        XCTAssertFalse(isTokenExpired(joinToken(exp: testNow.addingTimeInterval(3600)), now: testNow))
        XCTAssertFalse(
            isTokenExpired(joinToken(exp: testNow.addingTimeInterval(30)), now: testNow),
            "exactly 30 seconds left still starts"
        )
    }

    func testTokenWithLessThanThirtySecondsLeftIsRefused() {
        XCTAssertTrue(isTokenExpired(joinToken(exp: testNow.addingTimeInterval(29)), now: testNow))
        XCTAssertTrue(isTokenExpired(joinToken(exp: testNow), now: testNow))
        XCTAssertTrue(isTokenExpired(joinToken(exp: testNow.addingTimeInterval(-3600)), now: testNow))
    }

    func testTokenWithoutReadableExpiryIsLeftToTheServer() {
        XCTAssertFalse(isTokenExpired(joinToken(exp: nil), now: testNow))
        XCTAssertFalse(isTokenExpired("opaque-token", now: testNow))
    }
}
