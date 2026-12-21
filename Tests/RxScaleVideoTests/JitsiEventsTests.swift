import XCTest
@testable import RxScaleVideo

/// Jitsi's delegate calls as its SDK makes them: the name of the `JitsiMeetViewDelegate` method and
/// its data dictionary. `conferenceTerminated` carries `error` (the lib-jitsi-meet error name) only
/// when the conference failed.
final class JitsiEventsTests: XCTestCase {
    private let url = "\(testServer)/\(testRoom)"

    func testJoinedIsReported() {
        XCTAssertEqual(videoEvent(name: "conferenceJoined", data: ["url": url]), .joined)
    }

    func testTerminatedWithoutErrorIsLeft() {
        XCTAssertEqual(videoEvent(name: "conferenceTerminated", data: ["url": url]), .left)
        XCTAssertEqual(videoEvent(name: "conferenceTerminated", data: nil), .left)
    }

    /// On mobile Jitsi connects before the conference exists, so a token the server refuses while
    /// connecting never becomes a conference failure: the SDK only sends `conferenceTerminated`
    /// without `error` once that connection closes. The SDK checks `exp` before starting; a call
    /// the server ends straight away reports `.left`.
    func testTokenRefusedWhileConnectingEndsWithoutErrorAndIsLeft() {
        XCTAssertEqual(videoEvent(name: "conferenceTerminated", data: ["url": url]), .left)
        XCTAssertEqual(videoEvent(name: "conferenceTerminated", data: ["error": ""]), .left)
        XCTAssertEqual(videoEvent(name: "conferenceTerminated", data: ["error": " \n"]), .left, "a blank error is no error")
        XCTAssertEqual(videoEvent(name: "conferenceTerminated", data: ["error": NSNull()]), .left, "only a text is an error")
    }

    func testRefusedTokenIsTokenExpired() {
        for error in ["connection.passwordRequired", "conference.authenticationRequired", "conference.connectionError.notAllowed"] {
            XCTAssertEqual(videoEvent(name: "conferenceTerminated", data: ["error": error, "url": url]), .failed(.tokenExpired), error)
        }
    }

    func testBrokenConnectionIsOffline() {
        for error in ["connection.droppedError", "conference.connectionError"] {
            XCTAssertEqual(videoEvent(name: "conferenceTerminated", data: ["error": error]), .failed(.offline), error)
        }
    }

    func testOtherErrorsKeepJitsisName() {
        for error in ["conference.iceFailed", "connection.serverError", "conference.max_users", "connection.otherError"] {
            XCTAssertEqual(videoEvent(name: "conferenceTerminated", data: ["error": error]), .failed(.sdk(error)))
        }
    }

    /// Jitsi's sign that no conference runs any more and its view can be closed. After
    /// `conferenceTerminated` the screen drops it as a second end of the same call; without one,
    /// it ends the call so the screen cannot stay on a finished call.
    func testReadyToCloseIsTheEndOfTheCall() {
        XCTAssertEqual(videoEvent(name: "readyToClose", data: [:]), .left)
    }

    func testOtherDelegateCallsAreNotReported() {
        let others = [
            "conferenceWillJoin", "enterPictureInPicture", "participantJoined", "participantLeft",
            "audioMutedChanged", "videoMutedChanged", "endpointTextMessageReceived", "screenShareToggled",
            "chatMessageReceived", "chatToggled", "transcriptionChunkReceived", "customButtonPressed",
            "conferenceUniqueIdSet", "recordingStatusChanged", "",
        ]
        for name in others {
            XCTAssertNil(videoEvent(name: name, data: ["error": "conference.iceFailed"]), name)
        }
    }
}
