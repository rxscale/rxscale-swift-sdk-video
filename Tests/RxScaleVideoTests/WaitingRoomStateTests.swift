import XCTest
@_spi(RxScaleInternal) import RxScaleCore
@testable import RxScaleVideo

/// The waiting-room screen's state machine, without a screen. Times are on the waiting room's clock,
/// which goes on while the device sleeps.
final class WaitingRoomStateTests: XCTestCase {
    private let third = WaitingRoomStatus.waiting(position: 3, estimatedWaitMinutes: 30, doctorsOnline: 2)
    private let thirdPlace = WaitingPlace(position: 3, estimatedWaitMinutes: 30, doctorsOnline: 2)

    private var waiting: WaitingRoomState {
        WaitingRoomState().received(third)
    }

    func testBackgroundingWhileWaitingTurnsOnTheWarning() {
        let away = waiting.backgrounded(at: .seconds(1))
        XCTAssertTrue(away.leftApp)
        XCTAssertEqual(away.awaySince, .seconds(1))
        XCTAssertTrue(away.foregrounded(at: .seconds(2)).leftApp, "the warning stays after the return")
    }

    func testBackAfterMoreThan120SecondsTheOldPositionIsNotShownAndTheFirstStatusDecides() {
        let back = waiting.backgrounded(at: .seconds(1)).foregrounded(at: .seconds(1) + .milliseconds(120_001))
        XCTAssertEqual(back.phase, .checking)
        XCTAssertNil(back.place, "the stale position is dropped")

        XCTAssertEqual(back.received(.timedOut).phase, .timedOut)
        XCTAssertEqual(back.received(.allocated).phase, .connecting)
        let stillWaiting = back.received(.waiting(position: 5, estimatedWaitMinutes: 60, doctorsOnline: 1))
        XCTAssertEqual(stillWaiting.phase, .waiting)
        XCTAssertEqual(stillWaiting.place?.position, 5)
    }

    func testBackWithin120SecondsKeepsThePositionUntilTheNextStatus() {
        let back = waiting.backgrounded(at: .seconds(1)).foregrounded(at: .seconds(121))
        XCTAssertEqual(back.phase, .waiting)
        XCTAssertEqual(back.place, thirdPlace)
        XCTAssertNil(back.awaySince)
    }

    func testTheStatusesThatEndTheEntryLeadToTheirPhase() {
        XCTAssertEqual(waiting.received(.timedOut).phase, .timedOut)
        XCTAssertEqual(waiting.received(.cancelled).phase, .cancelled)
        XCTAssertEqual(waiting.unavailable().phase, .unavailable)
        XCTAssertTrue([WaitingPhase.timedOut, .cancelled, .left, .unavailable].allSatisfy { $0.ended })
        XCTAssertFalse(WaitingPhase.allCases.contains { $0.ended && $0.polls }, "an ended entry is not polled")
        XCTAssertEqual(WaitingPhase.allCases.filter { $0.polls }, [.checking, .waiting])
    }

    func testAFailedReadShowsTheConnectionProblemUntilTheNextStatus() {
        let failed = waiting.readFailed()
        XCTAssertTrue(failed.reconnecting)
        XCTAssertEqual(failed.place, thirdPlace)
        XCTAssertFalse(failed.received(third).reconnecting)
    }

    func testWhileThePatientLeavesOnlyAPositionCounts() {
        let leaving = waiting.leaveStarted()
        XCTAssertEqual(leaving.received(.cancelled), leaving, "the leave's own cancellation")
        XCTAssertEqual(leaving.received(.allocated), leaving, "a doctor's accept the leave cancels")
        XCTAssertEqual(leaving.leaveSucceeded().phase, .left)
        let failed = leaving.leaveFailedNow()
        XCTAssertTrue(failed.leaveFailed)
        XCTAssertFalse(failed.leaving)
        XCTAssertEqual(failed.received(.allocated).phase, .connecting, "after a failed leave the next status decides")
    }

    func testAStatusAfterTheEntryEndedChangesNothing() {
        let ended = waiting.received(.timedOut)
        XCTAssertEqual(ended.received(third), ended)
        let connecting = waiting.received(.allocated)
        XCTAssertEqual(connecting.received(.cancelled), connecting)
    }

    func testAFailedLoadOfTheCallKeepsItsReasonUntilTheNextAttempt() {
        let connecting = waiting.received(.allocated)
        for reason in [ConnectFailure.network, .expired, .other] {
            let failed = connecting.connectFailed(reason)
            XCTAssertEqual(failed.phase, .connectFailed)
            XCTAssertEqual(failed.connectFailure, reason)
            let again = failed.retryConnect()
            XCTAssertEqual(again.phase, .connecting)
            XCTAssertNil(again.connectFailure)
        }
        XCTAssertEqual(connecting.unavailable().phase, .unavailable, "an unknown entry ends while its call loads")
        XCTAssertEqual(connecting.connected().retryConnect().phase, .connecting, "a link that expired in the call loads a new one")
    }

    func testACallThatIsNotThereAnyMoreGoesBackToCheckingAndAllocatedIsReportedOnce() {
        let connecting = waiting.received(.allocated)
        XCTAssertTrue(connecting.allocationReported)

        let checking = connecting.recheck()
        XCTAssertEqual(checking.phase, .checking)
        XCTAssertTrue(checking.readLater, "the next read waits for the interval")
        XCTAssertTrue(checking.allocationReported, "Allocated was reported for this entry")
        XCTAssertFalse(checking.received(third).readLater, "a status ends the wait")
    }

    func testAScreenShownAgainAfterMoreThan120SecondsChecksWithoutTheWarning() {
        let shown = waiting.shownAgain(after: .milliseconds(120_001))
        XCTAssertEqual(shown.phase, .checking)
        XCTAssertNil(shown.place, "the stale position is dropped")
        XCTAssertFalse(shown.leftApp, "the patient did not leave the app")

        XCTAssertEqual(waiting.shownAgain(after: .seconds(120)), waiting, "within 120 s the place stays")
        let connecting = waiting.received(.allocated)
        XCTAssertEqual(connecting.shownAgain(after: .seconds(600)), connecting, "only a place goes stale")
    }

    func testAReadInterruptedByTheSystemReadsAgainAfterTheInterval() {
        let interrupted = waiting.readInterrupted()
        XCTAssertTrue(interrupted.reconnecting)
        XCTAssertTrue(interrupted.readLater, "no read at once, which could loop")
        XCTAssertEqual(interrupted.place, thirdPlace)
        let ended = waiting.received(.cancelled)
        XCTAssertEqual(ended.readInterrupted(), ended)
    }

    func testAnEndedEntryKeepsTheWarningAndTheTimeAwayOnly() {
        let away = waiting.readFailed().backgrounded(at: .seconds(3))
        let ended = away.received(.cancelled)
        var expected = WaitingRoomState()
        expected.phase = .cancelled
        expected.leftApp = true
        expected.awaySince = .seconds(3)
        XCTAssertEqual(ended, expected)
    }
}

/// What the screens of the app keep about an entry beyond one screen: its call and whether
/// `.allocated` was reported, for the last 4 entries.
final class WaitingRoomCallsTests: XCTestCase {
    private func payload(_ room: String) -> JoinPayload {
        JoinPayload(
            roomName: room,
            token: joinToken(exp: testNow.addingTimeInterval(7_200)),
            expiresAt: testNow.addingTimeInterval(7_200),
            serverURL: URL(string: "https://meet.example.com")!,
            displayTitle: nil
        )
    }

    func testForgettingTheCallKeepsWhetherAllocatedWasReported() {
        let calls = WaitingRoomCalls()
        calls.reportAllocation(for: "queue-0001")
        calls.set(payload("wr-1"), for: "queue-0001")
        calls.removePayload(for: "queue-0001")
        XCTAssertNil(calls.payload(for: "queue-0001"))
        XCTAssertTrue(calls.allocationReported(for: "queue-0001"))
        XCTAssertFalse(calls.allocationReported(for: "queue-0002"))
    }

    func testOnlyTheLastFourEntriesAreKept() {
        let calls = WaitingRoomCalls()
        for number in 1...5 {
            calls.reportAllocation(for: "queue-000\(number)")
            calls.set(payload("wr-\(number)"), for: "queue-000\(number)")
        }
        XCTAssertFalse(calls.allocationReported(for: "queue-0001"), "the oldest is gone")
        XCTAssertNil(calls.payload(for: "queue-0001"))
        XCTAssertEqual(calls.payload(for: "queue-0005")?.roomName, "wr-5")
        XCTAssertTrue(calls.allocationReported(for: "queue-0002"))
    }
}
