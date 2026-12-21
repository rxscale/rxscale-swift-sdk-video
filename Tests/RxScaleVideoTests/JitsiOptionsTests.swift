import XCTest
@testable import RxScaleVideo

/// What the call is started with. The adapter turns this description into Jitsi's options as is;
/// `JitsiAdapterTests` checks that on the iOS Simulator.
final class JitsiOptionsTests: XCTestCase {
    /// Jitsi's flag names (react/features/base/flags/constants.ts), all off.
    private let off = [
        "prejoinpage.enabled",
        "invite.enabled",
        "invite-dial-in.enabled",
        "video-share.enabled",
        "recording.enabled",
        "ios.recording.enabled",
        "live-streaming.enabled",
        "chat.enabled",
        "meeting-password.enabled",
        "security-options.enabled",
        "lobby-mode.enabled",
    ]

    func testStartsTheCallFromThePayload() {
        let payload = joinPayload()
        let conference = conferenceDescription(payload, fallbackSubject: testFallbackTitle)

        XCTAssertEqual(conference.serverURL.absoluteString, "https://meet.example.com")
        XCTAssertEqual(conference.room, "room-0001")
        XCTAssertEqual(conference.token, joinToken(exp: testNow.addingTimeInterval(3600)))
    }

    func testSubjectIsTheDisplayTitleAndTheNameIsReadOnly() {
        let conference = conferenceDescription(joinPayload(), fallbackSubject: testFallbackTitle)

        XCTAssertEqual(conference.subject, "Example Health consultation")
        XCTAssertEqual(conference.configOverrides, ["readOnlyName": true])
    }

    func testSubjectFallsBackWhenTheRoomHasNoTitle() {
        let conference = conferenceDescription(joinPayload(displayTitle: nil), fallbackSubject: testFallbackTitle)

        XCTAssertEqual(conference.subject, "Video consultation", "the room name is never shown as the title")
    }

    func testSwitchesOffPrejoinInviteShareRecordingStreamingChatAndLobbyPassword() {
        let conference = conferenceDescription(joinPayload(), fallbackSubject: testFallbackTitle)

        XCTAssertEqual(conference.featureFlags, Dictionary(uniqueKeysWithValues: off.map { ($0, false) }))
        XCTAssertEqual(disabledFeatureFlags, off)
    }

    func testPrintingTheDescriptionLeavesOutTokenRoomAndTitle() {
        let payload = joinPayload()
        let conference = conferenceDescription(payload, fallbackSubject: testFallbackTitle)
        var dumped = ""
        dump(conference, to: &dumped)
        let call = ActiveCall(id: 1, conference: conference)
        var dumpedCall = ""
        dump(call, to: &dumpedCall)

        for text in [String(describing: conference), String(reflecting: conference), dumped, "\(call)", dumpedCall] {
            XCTAssertEqual(patientData(in: text, token: payload.token), [], text)
            XCTAssertFalse(text.contains("meet.example.com"), text)
        }
        XCTAssertTrue(String(describing: conference).contains("<redacted>"))
    }
}
