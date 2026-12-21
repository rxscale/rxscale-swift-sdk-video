import XCTest
@_spi(RxScaleInternal) import RxScaleCore
@testable import RxScaleVideo

/// The screen's state machine, driven the way the view drives it: `appeared()` when the screen
/// appears, `join()` for "Join call" and "Try again" after a denied permission,
/// `retryConnection()` for "Try again" when offline, `receive(_:call:)` for Jitsi's delegate calls
/// (mapped by `videoEvent`), and `callViewRemoved(call:)` when the call's view leaves the screen.
final class VideoCallModelTests: XCTestCase {
    /// What VoiceOver was told, in order. Used on the main thread only.
    private final class Announcements {
        var texts: [String] = []
    }

    @MainActor
    private func makeModel(
        _ device: FakeDevice,
        _ events: EventList,
        payload: JoinPayload = joinPayload(),
        logger: RxLogger? = nil,
        announcements: Announcements = Announcements(),
        bundle: Bundle = videoBundle
    ) -> VideoCallModel {
        let model = VideoCallModel(
            payload: payload,
            fallbackTitle: testFallbackTitle,
            services: device.services,
            logger: logger,
            announce: { text in announcements.texts.append(text) },
            bundle: bundle,
            onEvent: { events.events.append($0) }
        )
        device.observed = model
        return model
    }

    /// The model after "Join call", in the call `id`.
    @MainActor
    private func startedCall(_ device: FakeDevice, _ events: EventList) async -> (VideoCallModel, Int) {
        device.grantAll()
        let model = makeModel(device, events)
        await model.appeared()
        await model.join()
        XCTAssertEqual(model.phase, .inCall)
        return (model, model.call?.id ?? -1)
    }

    @MainActor
    func testShowsTheRoomTitle() {
        XCTAssertEqual(makeModel(FakeDevice(), EventList()).title, "Example Health consultation")
    }

    @MainActor
    func testShowsADefaultTitleWhenTheRoomHasNone() {
        let model = makeModel(FakeDevice(), EventList(), payload: joinPayload(displayTitle: nil))
        XCTAssertEqual(model.title, "Video consultation")
    }

    @MainActor
    func testAsksForCameraAndMicrophone() async {
        let device = FakeDevice()
        let model = makeModel(device, EventList())
        await model.appeared()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(device.dialogs, [], "nothing is asked before Join call")

        await model.join()

        XCTAssertEqual(device.dialogs, [.camera, .microphone])
    }

    @MainActor
    func testStartsTheCallWhenBothAreAllowed() async {
        let device = FakeDevice()
        let events = EventList()
        let payload = joinPayload()
        let model = makeModel(device, events, payload: payload)
        await model.appeared()
        await model.join()

        XCTAssertEqual(model.phase, .inCall)
        XCTAssertEqual(model.call?.id, 1)
        let conference = model.call?.conference
        XCTAssertEqual(conference?.serverURL.absoluteString, "https://meet.example.com")
        XCTAssertEqual(conference?.room, "room-0001")
        XCTAssertEqual(conference?.token, payload.token)
        XCTAssertEqual(conference?.subject, "Example Health consultation")
        XCTAssertEqual(conference?.configOverrides, ["readOnlyName": true])
        XCTAssertEqual(conference?.featureFlags.count, 11)
        XCTAssertEqual(events.events, [], "joined comes from the video SDK, not from the start")
        XCTAssertEqual(preJoinContent(for: model.phase).buttons, [], "the call shows no pre-join action")
    }

    @MainActor
    func testStartsWithoutAskingWhenAlreadyAllowed() async {
        let device = FakeDevice()
        device.grantAll()
        let model = makeModel(device, EventList())
        await model.join()

        XCTAssertEqual(device.dialogs, [])
        XCTAssertEqual(model.phase, .inCall)
    }

    @MainActor
    func testDeniedCameraLinksToTheAppSettings() async {
        let device = FakeDevice()
        device.answers[.camera] = false
        let events = EventList()
        let model = makeModel(device, events)
        await model.join()

        XCTAssertEqual(model.phase, .cameraDenied)
        XCTAssertNil(model.call)
        XCTAssertEqual(events.events, [.failed(.cameraDenied)])
        XCTAssertEqual(preJoinContent(for: model.phase).buttons.map { $0.action }, [.openSettings, .join])

        model.openSettings()

        XCTAssertEqual(device.settingsOpened, 1)
        XCTAssertEqual(events.events, [.failed(.cameraDenied)], "opening the settings reports nothing")
    }

    @MainActor
    func testDeniedMicrophoneIsReported() async {
        let device = FakeDevice()
        device.answers[.microphone] = false
        let events = EventList()
        let model = makeModel(device, events)
        await model.join()

        XCTAssertEqual(model.phase, .microphoneDenied)
        XCTAssertEqual(events.events, [.failed(.microphoneDenied)])
    }

    @MainActor
    func testBothDeniedReportsTheCamera() async {
        let device = FakeDevice()
        device.access = [.camera: .denied, .microphone: .denied]
        let events = EventList()
        let model = makeModel(device, events)
        await model.join()

        XCTAssertEqual(model.phase, .cameraAndMicrophoneDenied)
        XCTAssertEqual(events.events, [.failed(.cameraDenied)], "one failure per refused start")
        XCTAssertEqual(device.dialogs, [], "iOS asks only once; a denied access goes through the settings")
    }

    @MainActor
    func testTryAgainAfterAllowingInSettingsStartsTheCall() async {
        let device = FakeDevice()
        device.access = [.camera: .denied, .microphone: .granted]
        let events = EventList()
        let model = makeModel(device, events)
        await model.join()
        XCTAssertEqual(model.phase, .cameraDenied)

        device.access[.camera] = .granted
        await model.join()

        XCTAssertEqual(model.phase, .inCall)
        XCTAssertEqual(events.events, [.failed(.cameraDenied)])
    }

    @MainActor
    func testExpiredTokenIsRefusedBeforeAnything() async {
        let device = FakeDevice()
        let events = EventList()
        let model = makeModel(device, events, payload: joinPayload(exp: testNow.addingTimeInterval(29)))
        XCTAssertEqual(model.phase, .tokenExpired, "the expired state shows from the first frame")

        await model.appeared()
        await model.appeared()
        await model.join()

        XCTAssertEqual(model.phase, .tokenExpired)
        XCTAssertEqual(events.events, [.failed(.tokenExpired)], "reported once, also when the screen appears again")
        XCTAssertEqual(device.dialogs, [])
        XCTAssertEqual(device.onlineChecks, 0)
        XCTAssertEqual(preJoinContent(for: model.phase).buttons, [], "the expired state has no button")
    }

    @MainActor
    func testTokenThatRunsOutOnThePreJoinScreenIsRefusedOnJoin() async {
        let device = FakeDevice()
        let events = EventList()
        let model = makeModel(device, events, payload: joinPayload(exp: testNow.addingTimeInterval(60)))
        await model.appeared()
        XCTAssertEqual(model.phase, .ready)

        device.now = testNow.addingTimeInterval(31)
        await model.join()

        XCTAssertEqual(model.phase, .tokenExpired)
        XCTAssertEqual(events.events, [.failed(.tokenExpired)])
        XCTAssertEqual(device.dialogs, [], "expiry is checked before asking")
    }

    /// A screen reader hears each change of state once, politely: the headline when the state has
    /// one (a refusal), else the message, as Android's live region reads the status line.
    @MainActor
    func testEachChangeOfStateIsAnnouncedOnceByItsStatusLine() async throws {
        let english = try languageBundle("en")
        let device = FakeDevice()
        device.answers[.camera] = false
        let announcements = Announcements()
        let model = makeModel(device, EventList(), announcements: announcements, bundle: english)
        await model.appeared()
        XCTAssertEqual(announcements.texts, [], "the first state is not a change")

        await model.join()
        XCTAssertEqual(model.phase, .cameraDenied)
        XCTAssertEqual(announcements.texts, ["Camera access is off"], "not the checks while iOS asks")

        await model.join()
        XCTAssertEqual(announcements.texts, ["Camera access is off"], "the same state again says nothing new")

        device.online = false
        await model.join()
        XCTAssertEqual(model.phase, .offline)
        device.online = true
        await model.retryConnection()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(announcements.texts, [
            "Camera access is off",
            "You are offline",
            "The call uses your camera and microphone.",
        ])
    }

    @MainActor
    func testTheCallAndItsEndAreAnnounced() async throws {
        let english = try languageBundle("en")
        let device = FakeDevice()
        device.grantAll()
        let announcements = Announcements()
        let model = makeModel(device, EventList(), announcements: announcements, bundle: english)
        await model.appeared()
        await model.join()
        let call = try XCTUnwrap(model.call?.id)
        XCTAssertEqual(announcements.texts, ["Call in progress"])

        model.receive(.left, call: call)
        XCTAssertEqual(announcements.texts, ["Call in progress", "The call uses your camera and microphone."])
    }

    @MainActor
    func testARefusalWhenTheScreenAppearsIsAnnouncedAndAStartingStateIsNot() async throws {
        let english = try languageBundle("en")
        let offline = FakeDevice()
        offline.online = false
        let heard = Announcements()
        await makeModel(offline, EventList(), announcements: heard, bundle: english).appeared()
        XCTAssertEqual(heard.texts, ["You are offline"])

        let expired = Announcements()
        let model = makeModel(FakeDevice(), EventList(), payload: joinPayload(exp: testNow.addingTimeInterval(29)), announcements: expired, bundle: english)
        await model.appeared()
        XCTAssertEqual(model.phase, .tokenExpired)
        XCTAssertEqual(expired.texts, [], "the screen starts in that state: nothing changed")
    }

    @MainActor
    func testOfflineAtStartIsReportedAndCanBeRetried() async {
        let device = FakeDevice()
        device.online = false
        let events = EventList()
        let model = makeModel(device, events)

        await model.appeared()
        await model.appeared()
        XCTAssertEqual(model.phase, .offline)
        XCTAssertEqual(events.events, [.failed(.offline)], "reported once, also when the screen appears again")
        XCTAssertEqual(preJoinContent(for: model.phase).buttons.map { $0.action }, [.retryConnection])

        await model.retryConnection()
        XCTAssertEqual(model.phase, .offline)
        XCTAssertEqual(events.events, [.failed(.offline), .failed(.offline)], "each try that fails is reported")

        device.online = true
        await model.retryConnection()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(events.events, [.failed(.offline), .failed(.offline)])
    }

    @MainActor
    func testOfflineOnJoinIsReported() async {
        let device = FakeDevice()
        let events = EventList()
        let model = makeModel(device, events)
        await model.appeared()

        device.online = false
        await model.join()

        XCTAssertEqual(model.phase, .offline)
        XCTAssertEqual(events.events, [.failed(.offline)])
        XCTAssertEqual(device.dialogs, [], "the connection is checked before asking")
    }

    @MainActor
    func testConnectionLostWhileThePermissionDialogIsOpenIsReported() async {
        let device = FakeDevice()
        device.holdDialogs = true
        let events = EventList()
        let model = makeModel(device, events)
        let tap = Task { await model.join() }

        await waitUntil("the camera dialog is open") { device.isDialogOpen }
        device.online = false
        device.answer(true)
        await waitUntil("the microphone dialog is open") { device.isDialogOpen }
        device.answer(true)
        await tap.value

        XCTAssertEqual(model.phase, .offline, "both checks run again after the answers")
        XCTAssertNil(model.call)
        XCTAssertEqual(events.events, [.failed(.offline)])
    }

    @MainActor
    func testReportsJitsisEventsDuringTheCall() async {
        let events = EventList()
        let (model, call) = await startedCall(FakeDevice(), events)

        model.receive(.joined, call: call)
        XCTAssertEqual(events.events, [.joined])
        XCTAssertEqual(model.phase, .inCall)

        model.receive(.left, call: call)
        XCTAssertEqual(events.events, [.joined, .left])
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNil(model.call, "the call's view leaves the screen")
    }

    @MainActor
    func testCallTheServerRefusesShowsTheExpiredState() async {
        let ends: [(RxVideoEvent, PreJoinPhase)] = [
            (.failed(.tokenExpired), .tokenExpired),
            (.failed(.offline), .offline),
            (.failed(.sdk("conference.iceFailed")), .ready),
        ]
        for (end, phase) in ends {
            let events = EventList()
            let (model, call) = await startedCall(FakeDevice(), events)
            model.receive(.joined, call: call)
            model.receive(end, call: call)

            XCTAssertEqual(model.phase, phase, "\(end)")
            XCTAssertEqual(events.events, [.joined, end])
        }
    }

    @MainActor
    func testEventsOutsideTheCallAreIgnored() async {
        let device = FakeDevice()
        device.grantAll()
        let events = EventList()
        let model = makeModel(device, events)
        model.receive(.joined, call: 1)
        model.receive(.left, call: 1)
        XCTAssertEqual(events.events, [], "no call yet")

        await model.join()
        let call = model.call?.id ?? -1
        model.receive(.failed(.offline), call: call + 1)
        XCTAssertEqual(events.events, [], "another call's event")
        XCTAssertEqual(model.phase, .inCall)
    }

    @MainActor
    func testJoinedIsReportedOncePerCall() async {
        let events = EventList()
        let (model, call) = await startedCall(FakeDevice(), events)

        model.receive(.joined, call: call)
        model.receive(.joined, call: call)
        model.receive(.left, call: call)
        model.receive(.joined, call: call)
        model.receive(.failed(.offline), call: call)
        model.receive(.left, call: call)

        XCTAssertEqual(events.events, [.joined, .left])
        XCTAssertEqual(model.phase, .ready)
    }

    @MainActor
    func testReadyToCloseEndsACallTheVideoSDKDidNotEnd() async {
        let events = EventList()
        let (model, call) = await startedCall(FakeDevice(), events)
        model.receive(.joined, call: call)

        model.receive(videoEvent(name: "readyToClose", data: [:])!, call: call)

        XCTAssertEqual(events.events, [.joined, .left])
        XCTAssertEqual(model.phase, .ready, "the screen does not stay on a finished call")
    }

    @MainActor
    func testReadyToCloseAfterTheEndIsNotReportedAgain() async {
        let events = EventList()
        let (model, call) = await startedCall(FakeDevice(), events)
        model.receive(.joined, call: call)
        model.receive(videoEvent(name: "conferenceTerminated", data: ["error": "connection.droppedError"])!, call: call)
        model.receive(videoEvent(name: "readyToClose", data: [:])!, call: call)

        XCTAssertEqual(events.events, [.joined, .failed(.offline)])
        XCTAssertEqual(model.phase, .offline)
    }

    @MainActor
    func testDoubleTapOnJoinStartsOneCall() async {
        let device = FakeDevice()
        device.grantAll()
        let model = makeModel(device, EventList())
        await model.appeared()

        let first = Task { await model.join() }
        let second = Task { await model.join() }
        await first.value
        await second.value

        XCTAssertEqual(model.call?.id, 1, "a second call was started")
        XCTAssertEqual(device.silencedDuring.count, 1)
    }

    @MainActor
    func testTappingJoinAgainWhileThePermissionDialogIsOpenAsksOnce() async {
        let device = FakeDevice()
        device.holdDialogs = true
        let model = makeModel(device, EventList())
        let tap = Task { await model.join() }
        await waitUntil("the camera dialog is open") { device.isDialogOpen }
        XCTAssertEqual(model.phase, .askingForPermissions)
        XCTAssertEqual(preJoinContent(for: model.phase).buttons.map { $0.enabled }, [false])

        await model.join()

        XCTAssertEqual(device.dialogs, [.camera])
        device.answer(true)
        await waitUntil("the microphone dialog is open") { device.isDialogOpen }
        device.answer(true)
        await tap.value
        XCTAssertEqual(device.dialogs, [.camera, .microphone])
        XCTAssertEqual(model.call?.id, 1)
    }

    /// The app removes the screen (navigates away, dismisses it) during the call: the call's view
    /// leaves the conference, and the app hears `.left` once.
    @MainActor
    func testRemovingTheCallViewDuringTheCallReportsLeftOnce() async {
        let events = EventList()
        let (model, call) = await startedCall(FakeDevice(), events)
        model.receive(.joined, call: call)

        model.callViewRemoved(call: call)
        model.callViewRemoved(call: call)
        model.receive(.left, call: call)
        model.receive(.failed(.offline), call: call)

        XCTAssertEqual(events.events, [.joined, .left])
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNil(model.call)
    }

    @MainActor
    func testRemovingTheCallViewBeforeJitsiJoinedReportsLeft() async {
        let events = EventList()
        let (model, call) = await startedCall(FakeDevice(), events)

        model.callViewRemoved(call: call)

        XCTAssertEqual(events.events, [.left], "a started call always ends with one event")
    }

    @MainActor
    func testTheCallViewLeavingAfterTheEndReportsNothingMore() async {
        let events = EventList()
        let (model, call) = await startedCall(FakeDevice(), events)
        model.receive(.joined, call: call)
        model.receive(.failed(.tokenExpired), call: call)

        model.callViewRemoved(call: call)

        XCTAssertEqual(events.events, [.joined, .failed(.tokenExpired)])
        XCTAssertEqual(model.phase, .tokenExpired)
    }

    @MainActor
    func testANewCallIgnoresTheEventsOfTheLastOne() async {
        let events = EventList()
        let (model, first) = await startedCall(FakeDevice(), events)
        model.receive(.joined, call: first)
        model.receive(.left, call: first)

        await model.join()
        let second = model.call?.id ?? -1
        XCTAssertNotEqual(second, first)
        model.receive(.left, call: first)
        model.callViewRemoved(call: first)
        XCTAssertEqual(model.phase, .inCall, "the last call's late events do not end this one")
        model.receive(.joined, call: second)

        XCTAssertEqual(events.events, [.joined, .left, .joined])
    }

    /// The app removed the screen during the call: SwiftUI released the screen and its model, and
    /// only the call's view still holds its handlers. Its removal and any late event arrive then:
    /// the end reaches the app once, nothing crashes, and the model goes with the handlers.
    @MainActor
    func testEventsAfterTheScreenIsGoneReachTheAppOnceWithoutCrashing() async {
        let events = EventList()
        weak var released: VideoCallModel?
        var handlers: CallViewHandlers?
        do {
            let (model, call) = await startedCall(FakeDevice(), events)
            model.receive(.joined, call: call)
            handlers = model.handlers(forCall: call)
            released = model
        }

        handlers?.onRemoved()
        handlers?.onEvent(.left)
        handlers?.onEvent(.failed(.offline))
        handlers?.onEvent(.joined)
        handlers?.onRemoved()

        XCTAssertEqual(events.events, [.joined, .left], "the end once; the late events are ignored")
        XCTAssertNotNil(released, "the handlers keep the model until their last event")
        handlers = nil
        XCTAssertNil(released, "nothing else keeps the model alive")
    }

    @MainActor
    func testStartingACallSilencesTheVideoSDKsLogFirst() async {
        let device = FakeDevice()
        _ = await startedCall(device, EventList())

        XCTAssertEqual(device.silencedDuring, [.askingForPermissions], "silenced before the call's view exists")
    }

    @MainActor
    func testAVideoSDKLogThatCannotBeSilencedIsReportedByName() async {
        let device = FakeDevice()
        device.grantAll()
        device.logCanBeSilenced = false
        let log = LogRecorder()
        let model = makeModel(device, EventList(), logger: log.logger)
        await model.join()

        XCTAssertEqual(model.phase, .inCall, "the call still starts")
        XCTAssertEqual(log.events, [RxLogEvent(name: "video_log_filter_unavailable", level: .warning)])
    }

    @MainActor
    func testNothingTheScreenLogsCarriesTheTokenTheTitleOrTheRoom() async {
        let device = FakeDevice()
        device.online = false
        device.access = [.camera: .denied, .microphone: .granted]
        device.logCanBeSilenced = false
        let log = LogRecorder()
        let events = EventList()
        let payload = joinPayload()
        let model = makeModel(device, events, payload: payload, logger: log.logger)

        await model.appeared()
        device.online = true
        await model.retryConnection()
        await model.join()
        device.access[.camera] = .granted
        await model.join()
        let call = model.call?.id ?? -1
        model.receive(.joined, call: call)
        model.receive(.failed(.sdk("conference.iceFailed")), call: call)

        XCTAssertFalse(log.events.isEmpty)
        for event in log.events {
            let text = event.name + " " + event.attributes.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            XCTAssertEqual(patientData(in: text, token: payload.token), [], text)
        }
        XCTAssertEqual(
            events.events,
            [.failed(.offline), .failed(.cameraDenied), .joined, .failed(.sdk("conference.iceFailed"))]
        )
    }
}
