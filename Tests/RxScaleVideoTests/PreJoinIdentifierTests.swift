import XCTest
@testable import RxScaleVideo

/// The pre-join screen's accessibility identifiers are a contract for UI automation, so the tests
/// spell each one out: the identifier of each state, the identifiers of the buttons each state
/// shows, and the identifiers of the screen's elements.
final class PreJoinIdentifierTests: XCTestCase {
    func testEachStateHasItsIdentifier() {
        let expected: [(PreJoinPhase, String)] = [
            (.ready, "rx_video_state_ready"),
            (.askingForPermissions, "rx_video_state_ready"),
            (.inCall, "rx_video_state_in_call"),
            (.cameraDenied, "rx_video_state_camera_denied"),
            (.microphoneDenied, "rx_video_state_microphone_denied"),
            (.cameraAndMicrophoneDenied, "rx_video_state_camera_and_microphone_denied"),
            (.tokenExpired, "rx_video_state_expired"),
            (.offline, "rx_video_state_offline"),
        ]
        for (phase, identifier) in expected {
            XCTAssertEqual(preJoinStateIdentifier(phase), identifier, "\(phase)")
        }
    }

    func testEachStateNamesItsButtons() {
        let denied = ["rx_video_open_settings", "rx_video_try_again"]
        let expected: [(PreJoinPhase, [String])] = [
            (.ready, ["rx_video_join"]),
            (.askingForPermissions, ["rx_video_join"]),
            (.inCall, []),
            (.cameraDenied, denied),
            (.microphoneDenied, denied),
            (.cameraAndMicrophoneDenied, denied),
            (.tokenExpired, []),
            (.offline, ["rx_video_retry_connection"]),
        ]
        for (phase, identifiers) in expected {
            XCTAssertEqual(preJoinContent(for: phase).buttons.map(preJoinButtonIdentifier), identifiers, "\(phase)")
        }
    }

    func testTheElementIdentifiers() {
        XCTAssertEqual(PreJoinIdentifier.logo, "rx_video_logo")
        XCTAssertEqual(PreJoinIdentifier.title, "rx_video_title")
        XCTAssertEqual(PreJoinIdentifier.status, "rx_video_status")
        XCTAssertEqual(PreJoinIdentifier.message, "rx_video_message")
        XCTAssertEqual(PreJoinIdentifier.join, "rx_video_join")
        XCTAssertEqual(PreJoinIdentifier.openSettings, "rx_video_open_settings")
        XCTAssertEqual(PreJoinIdentifier.tryAgain, "rx_video_try_again")
        XCTAssertEqual(PreJoinIdentifier.retryConnection, "rx_video_retry_connection")
    }
}
