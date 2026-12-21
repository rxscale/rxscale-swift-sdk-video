import XCTest
@testable import RxScaleVideo

/// What the pre-join screen shows in each phase, and which actions it offers.
final class PreJoinContentTests: XCTestCase {
    private let join = PreJoinButton(label: .join, action: .join, prominent: true, enabled: true)

    func testReadyOffersJoin() {
        XCTAssertEqual(
            preJoinContent(for: .ready),
            PreJoinContent(headline: nil, headlineIsError: false, message: .readyMessage, buttons: [join])
        )
    }

    func testJoinIsOffDuringThePermissionDialog() {
        var disabledJoin = join
        disabledJoin.enabled = false
        XCTAssertEqual(
            preJoinContent(for: .askingForPermissions),
            PreJoinContent(headline: nil, headlineIsError: false, message: .readyMessage, buttons: [disabledJoin])
        )
    }

    func testDeniedStatesLinkToTheSettingsAndTryAgain() {
        let buttons = [
            PreJoinButton(label: .openSettings, action: .openSettings, prominent: true, enabled: true),
            PreJoinButton(label: .tryAgain, action: .join, prominent: false, enabled: true),
        ]
        let headlines: [(PreJoinPhase, VideoText)] = [
            (.cameraDenied, .cameraDenied),
            (.microphoneDenied, .microphoneDenied),
            (.cameraAndMicrophoneDenied, .cameraAndMicrophoneDenied),
        ]
        for (phase, headline) in headlines {
            XCTAssertEqual(
                preJoinContent(for: phase),
                PreJoinContent(headline: headline, headlineIsError: true, message: .deniedMessage, buttons: buttons),
                "\(phase)"
            )
        }
    }

    func testExpiredOffersNothing() {
        XCTAssertEqual(
            preJoinContent(for: .tokenExpired),
            PreJoinContent(headline: .expired, headlineIsError: true, message: .expiredMessage, buttons: [])
        )
    }

    func testOfflineOffersTryAgain() {
        XCTAssertEqual(
            preJoinContent(for: .offline),
            PreJoinContent(
                headline: .offline,
                headlineIsError: true,
                message: .offlineMessage,
                buttons: [PreJoinButton(label: .tryAgain, action: .retryConnection, prominent: true, enabled: true)]
            )
        )
    }

    func testTheCallShowsNoAction() {
        XCTAssertEqual(
            preJoinContent(for: .inCall),
            PreJoinContent(headline: nil, headlineIsError: false, message: .inCall, buttons: [])
        )
    }

    func testPhasesThatCanStartACall() {
        let all: [PreJoinPhase] = [
            .ready, .askingForPermissions, .inCall, .cameraDenied, .microphoneDenied,
            .cameraAndMicrophoneDenied, .tokenExpired, .offline,
        ]
        XCTAssertEqual(all.filter { $0.canJoin }, [.ready, .cameraDenied, .microphoneDenied, .cameraAndMicrophoneDenied])
        XCTAssertEqual(all.map { $0.failure }, [
            nil, nil, nil, .cameraDenied, .microphoneDenied, .cameraDenied, .tokenExpired, .offline,
        ], "one failure per refused start: both denied is reported as the camera")
    }

    func testPermissionAnswers() {
        XCTAssertNil(permissionRefusal(camera: true, microphone: true))
        XCTAssertEqual(permissionRefusal(camera: false, microphone: true), .cameraDenied)
        XCTAssertEqual(permissionRefusal(camera: true, microphone: false), .microphoneDenied)
        XCTAssertEqual(permissionRefusal(camera: false, microphone: false), .cameraAndMicrophoneDenied)
    }

    func testWhereTheScreenGoesAfterTheCall() {
        XCTAssertEqual(phaseAfter(.joined), .inCall)
        XCTAssertEqual(phaseAfter(.left), .ready)
        XCTAssertEqual(phaseAfter(.failed(.tokenExpired)), .tokenExpired)
        XCTAssertEqual(phaseAfter(.failed(.offline)), .offline)
        XCTAssertEqual(phaseAfter(.failed(.sdk("conference.iceFailed"))), .ready)
    }

    /// What a screen reader announces on entering each state: the headline when the state has one,
    /// else the message; nothing while the checks run and iOS asks for the camera and microphone.
    func testTheStatusLineIsTheHeadlineElseTheMessageAndNothingWhileIOSAsks() {
        let expected: [(PreJoinPhase, VideoText?)] = [
            (.ready, .readyMessage),
            (.askingForPermissions, nil),
            (.inCall, .inCall),
            (.cameraDenied, .cameraDenied),
            (.microphoneDenied, .microphoneDenied),
            (.cameraAndMicrophoneDenied, .cameraAndMicrophoneDenied),
            (.tokenExpired, .expired),
            (.offline, .offline),
        ]
        for (phase, line) in expected {
            XCTAssertEqual(preJoinStatusLine(phase), line, "\(phase)")
        }
    }
}
