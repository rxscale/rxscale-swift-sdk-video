import XCTest
@_spi(RxScaleInternal) import RxScaleCore
@testable import RxScaleVideo

/// One waiting-room screen against a scripted server. The foreground, the waiting room's clock and
/// the video clock are the test's, so a stay in the background is a value, not a wait. The screen
/// is its model, driven as the view drives it: `appeared()`, the actions, the video call's events.
@MainActor
private final class Room {
    let server = WaitingRoomServer()
    let clock = ManualClock()
    let foreground: AppForeground
    let entry = WaitingRoomEntry(queueUid: testQueue, visitReason: "Medication review")
    let english: Bundle
    var videoNow = testNow
    var events: [String] = []
    var announcements: [String] = []

    private var shown: [WaitingRoomModel] = []

    init() throws {
        english = try languageBundle("en")
        foreground = AppForeground(isForeground: true, clock: clock.clock)
        WaitingRoomCalls.shared.clear()
        server.start()
        // The phone read when the screen appears: no number on file.
        server.answer(phoneRoute, phoneJSON(nil))
    }

    /// Takes every screen of the test off the screen and stops the server.
    func close() {
        for model in shown {
            model.disappeared()
        }
        shown = []
        server.stop()
        WaitingRoomCalls.shared.clear()
    }

    func show() -> WaitingRoomModel {
        let client = stubbedWaitingRoom(stubbedRxScale(), foreground: foreground)
        let model = WaitingRoomModel(
            entry: entry,
            client: client,
            videoNow: { [unowned self] in self.videoNow },
            announce: { [unowned self] text in self.announcements.append(text) },
            bundle: english,
            onEvent: { [unowned self] event in self.events.append(eventName(event)) }
        )
        shown.append(model)
        model.appeared()
        return model
    }

    /// A doctor takes the patient at the next status read; the video token expires at `exp`.
    func allocate(tokenExpiresAt exp: Date, heldToken: Bool = false) {
        server.answer(statusRoute, statusJSON("ALLOCATED"))
        answerVideoToken(exp: exp, held: heldToken)
    }

    func answerVideoToken(exp: Date, held: Bool = false) {
        server.answer(
            videoTokenRoute,
            .json("{\"token\":\"\(joinToken(exp: exp))\",\"video_room_id\":\"\(testVideoRoom)\"}"),
            held: held
        )
        server.answer(sdkConfigRoute, .json("{\"video\":{\"provider\":\"jitsi\",\"server_url\":\"https://meet.example.com\"}}"))
        server.answer(titleRoute, .json("{\"display_title\":\"Example Clinic\"}"))
    }

    /// The screen in the queue, third, with 30 minutes to wait and two doctors online.
    func waitInTheQueue(file: StaticString = #filePath, line: UInt = #line) async -> WaitingRoomModel {
        server.answer(statusRoute, statusJSON("WAITING", position: 3, waitMinutes: 30, doctors: 2))
        let model = show()
        await eventually("the place in the queue", file: file, line: line) {
            model.state.phase == .waiting && clock.sleeping == 1
        }
        XCTAssertEqual(position(model), 3, file: file, line: line)
        return model
    }

    /// The app goes to the background, and the screen has seen it.
    func leaveTheApp(_ model: WaitingRoomModel, file: StaticString = #filePath, line: UInt = #line) async {
        foreground.set(false)
        await eventually("the screen saw the app leave", file: file, line: line) {
            model.state.awaySince != nil && clock.sleeping == 0
        }
    }

    /// The text of the screen's element `id`, as UI automation reads it, in English.
    func text(_ model: WaitingRoomModel, _ id: String) -> String? {
        model.content(in: english).item(id)?.text
    }

    func has(_ model: WaitingRoomModel, _ id: String) -> Bool {
        model.content(in: english).item(id) != nil
    }

    func position(_ model: WaitingRoomModel) -> Int? {
        guard case .place(let position, _)? = model.content(in: english).item(WaitingRoomIdentifier.position)?.kind else {
            return nil
        }
        return position
    }

    func stateIdentifier(_ model: WaitingRoomModel) -> String {
        model.content(in: english).stateIdentifier
    }
}

/// Each test makes its `Room` and closes it at the end, which stops the screen's polling.
final class WaitingRoomModelTests: XCTestCase {
    @MainActor
    func testTheWaitingScreenShowsThePlaceTheWaitTheDoctorsAndTheVisitReason() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        await eventually("the phone section") { model.phone == .missing(saving: false, error: nil) }

        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_waiting")
        XCTAssertEqual(model.content(in: room.english).title, "Waiting room")
        XCTAssertEqual(room.text(model, "rx_waiting_estimated_wait"), "Estimated wait: 30 min")
        XCTAssertEqual(room.text(model, "rx_waiting_doctors_online"), "Doctors online: 2")
        XCTAssertEqual(room.text(model, "rx_waiting_visit_reason"), "Reason for your visit: Medication review")
        XCTAssertEqual(room.text(model, "rx_waiting_keep_open"), "Keep this app open while you wait. The video call starts here.")
        XCTAssertEqual(
            room.text(model, "rx_waiting_phone_prompt"),
            "Add a phone number so the practice can reach you if the video call fails."
        )
        XCTAssertEqual(room.text(model, "rx_waiting_leave"), "Leave the queue")
        XCTAssertFalse(room.has(model, "rx_waiting_leave_warning"), "no warning before the patient leaves the app")
        XCTAssertEqual(room.server.requests.first { $0.route == statusRoute }?.header("Authorization"), "Queue queue-0001")
        XCTAssertEqual(room.events, [])
    }

    @MainActor
    func testThePlaceIsOneElementWithTheNumberAsItsTextAndANewPlaceIsAnnounced() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()

        // UI automation finds the place by its identifier and reads the number from it; a screen
        // reader reads the number with its label as one element.
        let place = model.content(in: room.english).item("rx_waiting_position")
        XCTAssertEqual(place?.kind, .place(position: 3, label: "Your place in the queue"))
        XCTAssertEqual(place?.text, "3")
        XCTAssertFalse(room.has(model, "rx_waiting_status"), "the place replaces the status line")
        XCTAssertEqual(room.announcements, ["3, Your place in the queue"])

        room.server.answer(statusRoute, statusJSON("WAITING", position: 2, waitMinutes: 15, doctors: 2))
        room.clock.advance(by: .seconds(15))
        await eventually("the new place") { room.position(model) == 2 }
        XCTAssertEqual(room.announcements, ["3, Your place in the queue", "2, Your place in the queue"])
    }

    @MainActor
    func testWhenNextWithNoDoctorOnlineTheScreenSaysSo() async throws {
        let room = try Room()
        defer { room.close() }
        room.server.answer(statusRoute, statusJSON("WAITING", position: 1, waitMinutes: 0, doctors: 0))
        let model = room.show()
        await eventually("the place in the queue") { model.state.phase == .waiting }

        XCTAssertEqual(room.text(model, "rx_waiting_estimated_wait"), "You are next.")
        XCTAssertEqual(room.text(model, "rx_waiting_doctors_online"), "No doctor is online at the moment.")
    }

    @MainActor
    func testTheLeaveAppWarningAppearsOnBackgrounding() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()

        await room.leaveTheApp(model)

        XCTAssertEqual(
            room.text(model, "rx_waiting_leave_warning"),
            "You left the app. After about two minutes away, doctors no longer see you in the waiting room until you come back. "
                + "You keep your place in the queue."
        )
        XCTAssertFalse(room.has(model, "rx_waiting_keep_open"))
    }

    @MainActor
    func testTheLeaveAppWarningAppearsOnBackgroundingInGerman() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        let german = try languageBundle("de")

        await room.leaveTheApp(model)

        let content = model.content(in: german)
        XCTAssertEqual(
            content.item("rx_waiting_leave_warning")?.text,
            "Sie haben die App verlassen. Nach etwa zwei Minuten außerhalb der App sehen Ärztinnen und Ärzte Sie im "
                + "Wartezimmer erst wieder, wenn Sie zurückkommen. Ihr Platz in der Warteschlange bleibt erhalten."
        )
        XCTAssertEqual(content.title, "Wartezimmer")
    }

    @MainActor
    func testTheWarningIsAnnouncedWhenThePatientComesBack() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        await room.leaveTheApp(model)
        room.clock.advance(by: .seconds(10))

        room.foreground.set(true)
        await eventually("the screen saw the return") { model.state.awaySince == nil }

        XCTAssertEqual(room.announcements.last, room.text(model, "rx_waiting_leave_warning"))
    }

    /// iOS suspends the app in the background, so a read under way when the patient leaves ends
    /// after the return. The trip still counts: the warning shows, and after more than 120 s away
    /// the answer of that read is not shown as the place; the next read, at once, decides.
    @MainActor
    func testATripThatStartsDuringAReadStillWarnsAndChecksAfterMoreThan120Seconds() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        room.server.answer(statusRoute, statusJSON("WAITING", position: 2, waitMinutes: 15, doctors: 2), held: true)
        room.clock.advance(by: .seconds(15))
        await eventually("the read is under way") { room.server.count(statusRoute) == 2 }

        room.foreground.set(false)
        room.clock.advance(by: .seconds(121))
        room.foreground.set(true)
        room.server.answer(statusRoute, statusJSON("WAITING", position: 4, waitMinutes: 45, doctors: 2), held: true)
        room.server.releaseHeld()

        await eventually("the read on return") {
            room.server.count(statusRoute) == 3 && model.state.phase == .checking && model.state.leftApp
        }
        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_checking")
        XCTAssertNil(room.position(model), "the answer of the read under way is not shown")
        XCTAssertTrue(room.has(model, "rx_waiting_leave_warning"))

        room.server.releaseHeld()
        await eventually("the place the next read gives") { room.position(model) == 4 }
        XCTAssertTrue(room.has(model, "rx_waiting_leave_warning"), "the warning stays")
    }

    @MainActor
    func testATripThatStartsDuringAReadAndLastsLessThan120SecondsKeepsThePlace() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        room.server.answer(statusRoute, statusJSON("WAITING", position: 2, waitMinutes: 15, doctors: 2), held: true)
        room.clock.advance(by: .seconds(15))
        await eventually("the read is under way") { room.server.count(statusRoute) == 2 }

        room.foreground.set(false)
        room.clock.advance(by: .seconds(30))
        room.foreground.set(true)
        room.server.releaseHeld()

        await eventually("the place and the warning") { room.position(model) == 2 && model.state.leftApp }
        XCTAssertNil(model.state.awaySince, "back in the app")
    }

    /// Another screen of the app over the waiting room: no reads while it is hidden, so after more
    /// than 120 s its place is stale. The patient did not leave the app: no warning.
    @MainActor
    func testAScreenHiddenForMoreThan120SecondsChecksBeforeItShowsAPlaceWithoutTheWarning() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        model.disappeared()
        await eventually("the polling stopped") { room.clock.sleeping == 0 }
        room.clock.advance(by: .seconds(121))
        room.server.answer(statusRoute, statusJSON("WAITING", position: 2, waitMinutes: 15, doctors: 2), held: true)

        model.appeared()
        await eventually("the read when it appears again") { room.server.count(statusRoute) == 2 }

        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_checking")
        XCTAssertNil(room.position(model), "the stale position is not shown")
        XCTAssertFalse(room.has(model, "rx_waiting_leave_warning"), "the patient did not leave the app")
        XCTAssertTrue(room.has(model, "rx_waiting_keep_open"))

        room.server.releaseHeld()
        await eventually("the new place") { room.position(model) == 2 }
    }

    @MainActor
    func testAScreenHiddenForLessThan120SecondsKeepsItsPlaceUntilTheNextStatus() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        model.disappeared()
        await eventually("the polling stopped") { room.clock.sleeping == 0 }
        room.clock.advance(by: .seconds(119))
        room.server.answer(statusRoute, statusJSON("WAITING", position: 2, waitMinutes: 15, doctors: 2), held: true)

        model.appeared()
        await eventually("the read when it appears again") { room.server.count(statusRoute) == 2 }
        XCTAssertEqual(room.position(model), 3)

        room.server.releaseHeld()
        await eventually("the new place") { room.position(model) == 2 }
    }

    @MainActor
    func testNoRequestWhileTheAppIsInTheBackground() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        let before = room.server.count(statusRoute)

        await room.leaveTheApp(model)
        room.clock.advance(by: .seconds(600))
        await letOthersRun()

        XCTAssertEqual(room.server.count(statusRoute), before)
    }

    @MainActor
    func testAfterMoreThan120SecondsInTheBackgroundTheFirstStatusTimedOutShowsTheRejoinStateNotAStalePosition() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        await room.leaveTheApp(model)
        room.clock.advance(by: .seconds(121))
        // The answer waits, so the screen is seen between the return and the answer.
        room.server.answer(statusRoute, statusJSON("TIMED_OUT"), held: true)

        room.foreground.set(true)
        await eventually("the read on return") { room.server.count(statusRoute) == 2 && model.state.awaySince == nil }

        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_checking")
        XCTAssertNil(room.position(model), "the stale position is not shown")
        XCTAssertEqual(room.text(model, "rx_waiting_status"), "Checking your place in the queue…")

        room.server.releaseHeld()
        await eventually("the timed-out state") { model.state.phase == .timedOut }
        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_timed_out")
        XCTAssertEqual(room.text(model, "rx_waiting_status"), "You lost your place in the queue")
        XCTAssertEqual(room.text(model, "rx_waiting_message"), "You were away from the app for too long.")
        XCTAssertNil(room.position(model))
        XCTAssertEqual(room.events, ["timed_out"])

        XCTAssertEqual(room.text(model, "rx_waiting_rejoin"), "Join the queue again")
        model.perform(.rejoin)
        XCTAssertEqual(room.events, ["timed_out", "rejoin_requested"])
    }

    @MainActor
    func testBackWithin120SecondsTheScreenKeepsThePositionUntilTheNextStatus() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        await room.leaveTheApp(model)
        room.clock.advance(by: .seconds(119))
        room.server.answer(statusRoute, statusJSON("WAITING", position: 2, waitMinutes: 15, doctors: 2), held: true)

        room.foreground.set(true)
        await eventually("the read on return") { room.server.count(statusRoute) == 2 && model.state.awaySince == nil }

        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_waiting")
        XCTAssertEqual(room.position(model), 3)
        XCTAssertTrue(room.has(model, "rx_waiting_leave_warning"))

        room.server.releaseHeld()
        await eventually("the new place") { room.position(model) == 2 }
    }

    @MainActor
    func testADoctorTakingThePatientHandsOverToTheVideoCall() async throws {
        let room = try Room()
        defer { room.close() }
        room.allocate(tokenExpiresAt: testNow.addingTimeInterval(7_200))
        let model = room.show()

        await eventually("the call") { model.call != nil }
        let call = try XCTUnwrap(model.call)
        XCTAssertEqual(call.roomName, testVideoRoom)
        XCTAssertEqual(call.displayTitle, "Example Clinic")
        XCTAssertEqual(call.serverURL.absoluteString, "https://meet.example.com")
        XCTAssertEqual(room.events, ["allocated"])
        XCTAssertEqual(room.server.requests.first { $0.route == videoTokenRoute }?.header("Authorization"), "Queue queue-0001")

        model.videoEvent(.failed(.cameraDenied))
        XCTAssertEqual(
            room.events,
            ["allocated", "video_failed_cameraDenied"],
            "the video call's events reach the app through the waiting room"
        )
        XCTAssertNotNil(model.call, "the pre-join screen shows the denied state itself")
    }

    /// The app shows the screen again for the same entry, after a doctor took the patient: the new
    /// screen shows the same call and does not report `.allocated` again.
    @MainActor
    func testANewScreenForTheSameEntryDoesNotReportAllocatedAgain() async throws {
        let room = try Room()
        defer { room.close() }
        room.allocate(tokenExpiresAt: testNow.addingTimeInterval(7_200))
        let first = room.show()
        await eventually("the call") { first.call != nil }
        let call = first.call
        first.disappeared()

        room.server.answer(statusRoute, statusJSON("ALLOCATED"))
        let second = room.show()
        await eventually("the call on the new screen") { second.call != nil }

        XCTAssertEqual(second.call, call, "the same call")
        XCTAssertEqual(room.server.count(videoTokenRoute), 1, "no new video token")
        XCTAssertEqual(room.events, ["allocated"])
    }

    @MainActor
    func testADoctorWhoIsReadyIsAnnounced() async throws {
        let room = try Room()
        defer { room.close() }
        room.allocate(tokenExpiresAt: testNow.addingTimeInterval(7_200), heldToken: true)
        let model = room.show()

        await eventually("the connecting state") { model.state.phase == .connecting && room.server.count(videoTokenRoute) == 1 }
        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_connecting")
        XCTAssertEqual(room.text(model, "rx_waiting_status"), "A doctor is ready for you")
        XCTAssertEqual(room.text(model, "rx_waiting_message"), "Loading the video call…")
        XCTAssertEqual(room.announcements, ["A doctor is ready for you"])

        room.server.releaseHeld()
        await eventually("the call") { model.call != nil }
    }

    @MainActor
    func testACallThatCannotBeLoadedOffersToTryAgain() async throws {
        let room = try Room()
        defer { room.close() }
        room.server.answer(statusRoute, statusJSON("ALLOCATED"))
        // A GET is tried three times on a 503.
        for _ in 0..<3 {
            room.server.answer(videoTokenRoute, .json("{\"error\":\"Service unavailable\"}", status: 503))
        }
        let model = room.show()

        await eventually("the failed state") { model.state.phase == .connectFailed }
        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_connect_failed")
        XCTAssertEqual(room.text(model, "rx_waiting_status"), "The video call could not be loaded")
        XCTAssertEqual(room.text(model, "rx_waiting_message"), "Try again in a moment. The doctor is waiting for you.")
        XCTAssertEqual(room.text(model, "rx_waiting_retry"), "Try again")

        room.answerVideoToken(exp: testNow.addingTimeInterval(7_200))
        model.perform(.retry)
        await eventually("the call") { model.call != nil }
        XCTAssertEqual(room.events, ["allocated"], "Allocated is reported once")
    }

    @MainActor
    func testANetworkFailureLoadingTheCallAsksToCheckTheConnection() async throws {
        let room = try Room()
        defer { room.close() }
        room.server.answer(statusRoute, statusJSON("ALLOCATED"))
        // A GET is tried three times when the connection breaks.
        for _ in 0..<3 {
            room.server.answer(videoTokenRoute, .failure(URLError(.networkConnectionLost)))
        }
        let model = room.show()

        await eventually("the failed state") { model.state.phase == .connectFailed }
        XCTAssertEqual(room.text(model, "rx_waiting_status"), "The video call could not be loaded")
        XCTAssertEqual(
            room.text(model, "rx_waiting_message"),
            "Check your connection, then try again. The doctor is waiting for you."
        )
        XCTAssertTrue(room.has(model, "rx_waiting_retry"))
    }

    @MainActor
    func testAnEntryWhoseCallIsNotFoundEndsAsUnavailable() async throws {
        let room = try Room()
        defer { room.close() }
        room.server.answer(statusRoute, statusJSON("ALLOCATED"))
        room.server.answer(videoTokenRoute, .json("{\"error\":\"Resource not found\"}", status: 404))
        let model = room.show()

        await eventually("the unavailable state") { model.state.phase == .unavailable }
        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_unavailable")
        XCTAssertEqual(room.text(model, "rx_waiting_status"), "This place in the queue is not available")
        XCTAssertTrue(room.has(model, "rx_waiting_rejoin"))
        XCTAssertEqual(room.events, ["allocated", "failed_notFound"])
    }

    @MainActor
    func testAnExpiredCallInMemoryIsReplacedByANewOne() async throws {
        let room = try Room()
        defer { room.close() }
        let expired = testNow.addingTimeInterval(-60)
        WaitingRoomCalls.shared.set(
            JoinPayload(
                roomName: testVideoRoom,
                token: joinToken(exp: expired),
                expiresAt: expired,
                serverURL: URL(string: "https://meet.example.com")!,
                displayTitle: "Example Clinic"
            ),
            for: testQueue
        )
        room.allocate(tokenExpiresAt: testNow.addingTimeInterval(7_200))
        let model = room.show()

        await eventually("the call") { model.call != nil }
        XCTAssertEqual(room.server.count(videoTokenRoute), 1, "a new video token")
        XCTAssertEqual(try XCTUnwrap(model.call).token, joinToken(exp: testNow.addingTimeInterval(7_200)))
        XCTAssertEqual(room.events, ["allocated"])
    }

    @MainActor
    func testACallLinkThatExpiresOnThePreJoinScreenIsLoadedAgain() async throws {
        let room = try Room()
        defer { room.close() }
        room.allocate(tokenExpiresAt: testNow.addingTimeInterval(60))
        let model = room.show()
        await eventually("the call") { model.call != nil }

        room.answerVideoToken(exp: testNow.addingTimeInterval(7_200))
        room.videoNow = testNow.addingTimeInterval(120)
        model.videoEvent(.failed(.tokenExpired))

        await eventually("a new link") { room.server.count(videoTokenRoute) == 2 && model.call != nil }
        XCTAssertEqual(
            try XCTUnwrap(model.call).token,
            joinToken(exp: testNow.addingTimeInterval(7_200)),
            "the waiting room loads a new link instead of the appointment's expired message"
        )
        XCTAssertEqual(room.events, ["allocated", "video_failed_tokenExpired"])
    }

    @MainActor
    func testACallLinkThatHasExpiredWhenItArrivesSaysSoInTheWaitingRoomsWords() async throws {
        let room = try Room()
        defer { room.close() }
        room.allocate(tokenExpiresAt: testNow.addingTimeInterval(-60))
        let model = room.show()

        await eventually("the failed state") { model.state.phase == .connectFailed }
        XCTAssertEqual(room.text(model, "rx_waiting_status"), "The link to the video call has expired")
        XCTAssertEqual(room.text(model, "rx_waiting_message"), "Check the date and time of your device, then try again.")
        XCTAssertNil(model.call)
        XCTAssertNil(WaitingRoomCalls.shared.payload(for: testQueue), "an expired link is not kept")

        room.answerVideoToken(exp: testNow.addingTimeInterval(7_200))
        model.perform(.retry)
        await eventually("the call") { model.call != nil }
    }

    @MainActor
    func testACallThatIsNotThereAnyMoreGoesBackToCheckingAndTheNextStatusDecides() async throws {
        let room = try Room()
        defer { room.close() }
        room.server.answer(statusRoute, statusJSON("ALLOCATED"))
        // As when the entry was cancelled after a doctor took the patient.
        room.server.answer(videoTokenRoute, .json("{\"error\":\"Not yet allocated to a doctor\"}", status: 400))
        let model = room.show()

        await eventually("back to checking, waiting for the next read") {
            room.server.count(videoTokenRoute) == 1 && model.state.phase == .checking && room.clock.sleeping == 1
        }
        XCTAssertFalse(room.has(model, "rx_waiting_retry"), "no Try again that cannot succeed")
        XCTAssertEqual(room.server.count(statusRoute), 1, "the next read keeps the 15 s rhythm, no loop")

        room.server.answer(statusRoute, statusJSON("CANCELLED"))
        room.clock.advance(by: .seconds(16))

        await eventually("the cancelled state") { model.state.phase == .cancelled }
        XCTAssertEqual(room.events, ["allocated", "cancelled"])
    }

    @MainActor
    func testAllocatedIsReportedOnceWhenTheEntryIsAllocatedAgainAfterACheck() async throws {
        let room = try Room()
        defer { room.close() }
        room.server.answer(statusRoute, statusJSON("ALLOCATED"))
        room.server.answer(videoTokenRoute, .json("{\"error\":\"Not yet allocated to a doctor\"}", status: 400))
        let model = room.show()
        await eventually("back to checking") { model.state.phase == .checking && room.clock.sleeping == 1 }

        room.allocate(tokenExpiresAt: testNow.addingTimeInterval(7_200))
        room.clock.advance(by: .seconds(15))

        await eventually("the call") { model.call != nil }
        XCTAssertEqual(room.events, ["allocated"])
    }

    /// The API's fixed `400 {"error": "Bad request"}` is its answer for a failure of its own, and a
    /// status read has no input that can be wrong: the patient keeps their place.
    @MainActor
    func testTheAPIsFixedBadRequestOnAStatusReadKeepsThePlaceAndTheNextReadDecides() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()

        room.server.answer(statusRoute, .json("{\"error\":\"Bad request\"}", status: 400))
        room.clock.advance(by: .seconds(15))
        await eventually("the failed read, and the next one waits") {
            room.server.count(statusRoute) == 2 && model.state.reconnecting && room.clock.sleeping == 1
        }
        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_waiting")
        XCTAssertEqual(room.position(model), 3, "the place stays")
        XCTAssertFalse(room.has(model, "rx_waiting_rejoin"))

        room.server.answer(statusRoute, statusJSON("WAITING", position: 2, waitMinutes: 15, doctors: 2))
        room.clock.advance(by: .seconds(15))
        await eventually("the new place") { room.position(model) == 2 && !model.state.reconnecting }
        XCTAssertEqual(room.events, [], "no failure: the wait goes on")
    }

    @MainActor
    func testAConnectionProblemIsShownAndAnnounced() async throws {
        let room = try Room()
        defer { room.close() }
        // A GET is tried three times on a 502.
        for _ in 0..<3 {
            room.server.answer(statusRoute, .json("{\"error\":\"Bad gateway\"}", status: 502))
        }
        let model = room.show()

        await eventually("the connection problem") { model.state.reconnecting }
        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_checking")
        XCTAssertEqual(room.text(model, "rx_waiting_reconnecting"), "Connection problem. Trying again…")
        XCTAssertEqual(room.announcements, ["Connection problem. Trying again…"])
    }

    @MainActor
    func testLeavingTheQueueDeletesTheEntryAndReportsLeft() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        room.server.answer(leaveRoute, .json("{\"message\":\"Registration cancelled\"}"))

        model.perform(.leave)

        await eventually("the left state") { model.state.phase == .left }
        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_left")
        XCTAssertEqual(room.server.requests.filter { $0.route == leaveRoute }.map { $0.header("Authorization") }, ["Queue queue-0001"])
        XCTAssertEqual(room.events, ["left"])
        XCTAssertEqual(room.text(model, "rx_waiting_status"), "You left the queue")
        XCTAssertEqual(room.text(model, "rx_waiting_message"), "You are no longer in the queue.")
        XCTAssertTrue(room.has(model, "rx_waiting_rejoin"))
    }

    @MainActor
    func testAFailedLeaveKeepsThePatientInTheQueueAndSaysSo() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        room.server.answer(leaveRoute, .json("{\"error\":\"Resource not found\"}", status: 404))

        model.perform(.leave)

        await eventually("the failed leave") { model.state.leaveFailed }
        XCTAssertEqual(room.text(model, "rx_waiting_leave_failed"), "You could not leave the queue. Try again.")
        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_waiting")
        XCTAssertEqual(model.content(in: room.english).item("rx_waiting_leave")?.kind, .button(
            label: "Leave the queue",
            action: .leave,
            prominent: false,
            enabled: true
        ))
        XCTAssertEqual(room.events, [])
    }

    /// A final status that comes while the leave is under way is not taken, and ends the polling.
    /// When the leave then fails, the patient is still in the queue: the polling starts again and
    /// the next status decides.
    @MainActor
    func testThePollingStartsAgainAfterALeaveThatFailed() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        room.server.answer(leaveRoute, .json("{\"error\":\"Internal server error\"}", status: 500), held: true)
        model.perform(.leave)
        await eventually("the leave is under way") { room.server.count(leaveRoute) == 1 && model.state.leaving }

        room.server.answer(statusRoute, statusJSON("CANCELLED"))
        room.clock.advance(by: .seconds(15))
        await eventually("the status during the leave ended the polling") {
            room.server.count(statusRoute) == 2 && room.clock.sleeping == 0
        }
        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_waiting", "the leave decides, not that status")

        room.server.answer(statusRoute, statusJSON("WAITING", position: 2, waitMinutes: 15, doctors: 2))
        room.server.releaseHeld()

        await eventually("the next status") { model.state.leaveFailed && room.position(model) == 2 }
        XCTAssertEqual(room.server.count(statusRoute), 3)
        XCTAssertEqual(room.events, [])
        await eventually("the polling goes on") { room.clock.sleeping == 1 }
    }

    /// The HTTP stack can report a cancellation nobody asked for. The screen does not wait without
    /// reads: it reads again after the interval.
    @MainActor
    func testAReadCancelledByTheSystemIsReadAgainAfterTheInterval() async throws {
        let room = try Room()
        defer { room.close() }
        room.server.answer(statusRoute, .failure(URLError(.cancelled)))
        let model = room.show()

        await eventually("the connection problem, and the next read waits") { model.state.reconnecting && room.clock.sleeping == 1 }
        XCTAssertEqual(room.server.count(statusRoute), 1)

        room.server.answer(statusRoute, statusJSON("WAITING", position: 3, waitMinutes: 30, doctors: 2))
        room.clock.advance(by: .seconds(15))
        await eventually("the place") { room.position(model) == 3 }
    }

    @MainActor
    func testACallLoadCancelledByTheSystemOffersToTryAgain() async throws {
        let room = try Room()
        defer { room.close() }
        room.server.answer(statusRoute, statusJSON("ALLOCATED"))
        room.server.answer(videoTokenRoute, .failure(URLError(.cancelled)))
        let model = room.show()

        await eventually("the failed state") { model.state.phase == .connectFailed }
        XCTAssertEqual(room.text(model, "rx_waiting_message"), "Try again in a moment. The doctor is waiting for you.")
        XCTAssertTrue(room.has(model, "rx_waiting_retry"))
    }

    @MainActor
    func testACancelledEntryReportsCancelled() async throws {
        let room = try Room()
        defer { room.close() }
        room.server.answer(statusRoute, statusJSON("CANCELLED"))
        let model = room.show()

        await eventually("the cancelled state") { model.state.phase == .cancelled }
        XCTAssertEqual(room.stateIdentifier(model), "rx_waiting_state_cancelled")
        XCTAssertEqual(room.text(model, "rx_waiting_status"), "Your place in the queue was cancelled")
        XCTAssertEqual(room.text(model, "rx_waiting_message"), "You are no longer in the queue.")
        XCTAssertEqual(room.events, ["cancelled"])
    }

    @MainActor
    func testAnEntryThatCannotBeReadReportsWhy() async throws {
        let room = try Room()
        defer { room.close() }
        room.server.answer(statusRoute, .json("{\"error\":\"Resource not found\"}", status: 404))
        let model = room.show()

        await eventually("the unavailable state") { model.state.phase == .unavailable }
        XCTAssertEqual(room.events, ["failed_notFound"])
    }

    @MainActor
    func testAMissingPhoneNumberCanBeAddedWithPut() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        await eventually("the phone field") { model.phone == .missing(saving: false, error: nil) }
        XCTAssertEqual(model.content(in: room.english).item("rx_waiting_phone_input")?.kind, .phoneField(
            label: "Phone number",
            enabled: true,
            invalid: false
        ))
        XCTAssertEqual(model.content(in: room.english).item("rx_waiting_phone_save")?.kind, .button(
            label: "Save number",
            action: .savePhone,
            prominent: false,
            enabled: false
        ))
        room.server.answer(setPhoneRoute, .json("{\"message\":\"Phone number updated\"}"))
        room.server.answer(phoneRoute, phoneJSON("***0100"))

        model.phoneInput = "555-0100"
        model.perform(.savePhone)

        await eventually("the number on file") { model.phone == .onFile("***0100") }
        XCTAssertEqual(room.text(model, "rx_waiting_phone_on_file"), "The practice can reach you at ***0100.")
        XCTAssertFalse(room.has(model, "rx_waiting_phone_input"))
        XCTAssertEqual(model.phoneInput, "")
        let put = room.server.requests.filter { $0.route == setPhoneRoute }
        XCTAssertEqual(put.count, 1)
        XCTAssertEqual(put.first?.json, .object(["phone_number": .string("555-0100")]))
        XCTAssertEqual(put.first?.header("Authorization"), "Queue queue-0001")
    }

    @MainActor
    func testANumberAlreadyOnFileShowsThatNumber() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        await eventually("the phone field") { model.phone == .missing(saving: false, error: nil) }
        room.server.answer(setPhoneRoute, .json("{\"error\":\"A phone number is already on file\"}", status: 409))
        room.server.answer(phoneRoute, phoneJSON("***0100"))

        model.phoneInput = "555-0199"
        model.perform(.savePhone)

        await eventually("the number on file") { model.phone == .onFile("***0100") }
        XCTAssertFalse(room.has(model, "rx_waiting_phone_input"))
    }

    @MainActor
    func testANumberTheServerRefusesSaysWhatIsExpected() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()
        await eventually("the phone field") { model.phone == .missing(saving: false, error: nil) }
        room.server.answer(
            setPhoneRoute,
            .json("{\"error\":{\"phone_number\":[\"Length must be between 5 and 20.\"]}}", status: 400)
        )

        model.phoneInput = "5550"
        model.perform(.savePhone)

        await eventually("the phone error") { model.phone == .missing(saving: false, error: .invalid) }
        XCTAssertEqual(room.text(model, "rx_waiting_phone_error"), "Enter a phone number with 5 to 20 characters.")
        if case .phoneField(_, _, let invalid)? = model.content(in: room.english).item("rx_waiting_phone_input")?.kind {
            XCTAssertTrue(invalid)
        } else {
            XCTFail("the field stays")
        }
    }

    @MainActor
    func testPollingStopsWhenTheScreenDisappearsAndReadsAtOnceWhenItAppears() async throws {
        let room = try Room()
        defer { room.close() }
        let model = await room.waitInTheQueue()

        model.disappeared()
        await eventually("the polling stopped") { room.clock.sleeping == 0 }
        room.clock.advance(by: .seconds(60))
        await letOthersRun()
        XCTAssertEqual(room.server.count(statusRoute), 1)

        room.server.answer(statusRoute, statusJSON("WAITING", position: 2, waitMinutes: 15, doctors: 2))
        model.appeared()
        await eventually("the read when it appears again") { room.position(model) == 2 }
        XCTAssertEqual(room.server.count(statusRoute), 2)
    }
}
