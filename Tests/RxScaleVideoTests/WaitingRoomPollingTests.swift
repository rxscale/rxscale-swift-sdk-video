import XCTest
@_spi(RxScaleInternal) import RxScaleCore
@testable import RxScaleVideo
#if canImport(UIKit)
import UIKit
#endif

private let third = WaitingRoomStatus.waiting(position: 3, estimatedWaitMinutes: 30, doctorsOnline: 2)

/// What one run of `pollStatus` saw, from any thread: the time of every read on the test's clock, every
/// event, and how the run ended.
private final class PollRun: @unchecked Sendable {
    private let lock = NSLock()
    private var storedReads: [Duration] = []
    private var storedEvents: [String] = []
    private var storedStamps: [Duration] = []
    private var storedFailure: Error?
    private var storedFinished = false

    var reads: [Duration] {
        lock.lock()
        defer { lock.unlock() }
        return storedReads
    }

    var events: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storedEvents
    }

    /// The time of each foreground event.
    var stamps: [Duration] {
        lock.lock()
        defer { lock.unlock() }
        return storedStamps
    }

    var failure: Error? {
        lock.lock()
        defer { lock.unlock() }
        return storedFailure
    }

    var finished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return storedFinished
    }

    /// Records a read at `time` and returns its number, from 0.
    func read(at time: Duration) -> Int {
        lock.lock()
        defer { lock.unlock() }
        storedReads.append(time)
        return storedReads.count - 1
    }

    func record(_ event: PollEvent) {
        lock.lock()
        storedEvents.append(describe(event))
        if case .foreground(_, let time) = event {
            storedStamps.append(time)
        }
        lock.unlock()
    }

    func end(_ failure: Error?) {
        lock.lock()
        storedFinished = failure == nil
        storedFailure = failure
        lock.unlock()
    }

    private var task: Task<Void, Never>?

    func keep(_ task: Task<Void, Never>) {
        lock.lock()
        self.task = task
        lock.unlock()
    }

    /// Cancels the polling.
    func stop() {
        lock.lock()
        let task = self.task
        lock.unlock()
        task?.cancel()
    }
}

/// An event as the tests compare it.
private func describe(_ event: PollEvent) -> String {
    switch event {
    case .foreground(let inForeground, _):
        return inForeground ? "foreground" : "background"
    case .status(let status):
        switch status {
        case .waiting(let position, _, _):
            return "waiting \(position)"
        case .allocated:
            return "allocated"
        case .timedOut:
            return "timedOut"
        case .cancelled:
            return "cancelled"
        }
    case .failed(let error):
        return "failed \(errorCase(error))"
    }
}

/// The status polling behind `WaitingRoomClient.updates`, on the test's clock: every 15 s while the
/// app is in the foreground, nothing in the background. The clock moves only when the test moves
/// it, so each check first waits until the polling sleeps again or waits for the foreground.
final class WaitingRoomPollingTests: XCTestCase {
    /// Starts `pollStatus` with `answers` for its reads (by their number, from 0) and records what it does.
    /// The test stops it with `run.stop()`.
    private func start(
        _ foreground: AppForeground,
        _ clock: ManualClock,
        readAtOnce: Bool = true,
        answers: @escaping @Sendable (Int) async throws -> WaitingRoomStatus
    ) -> PollRun {
        let run = PollRun()
        let interval = WaitingRoomClient.pollInterval
        run.keep(Task.detached {
            do {
                try await pollStatus(
                    foreground: foreground,
                    interval: interval,
                    readAtOnce: readAtOnce,
                    emit: { event in run.record(event) },
                    fetch: { try await answers(run.read(at: clock.now)) }
                )
                run.end(nil)
            } catch {
                run.end(error)
            }
        })
        return run
    }

    /// Waits until the polling sleeps on the clock until its next read.
    @MainActor
    private func untilAsleep(_ clock: ManualClock, file: StaticString = #filePath, line: UInt = #line) async {
        await eventually("the polling sleeps until its next read", file: file, line: line) { clock.sleeping == 1 }
    }

    @MainActor
    func testPollsAtOnceThenEvery15SecondsInTheForeground() async {
        let clock = ManualClock()
        let run = start(AppForeground(isForeground: true, clock: clock.clock), clock) { _ in third }
        defer { run.stop() }
        await untilAsleep(clock)
        XCTAssertEqual(run.reads, [.zero])

        clock.advance(by: .milliseconds(14_999))
        await letOthersRun()
        XCTAssertEqual(run.reads, [.zero], "not before 15 s")

        clock.advance(by: .milliseconds(1))
        await eventually("the second read") { run.reads.count == 2 && clock.sleeping == 1 }
        clock.advance(by: .seconds(15))
        await eventually("the third read") { run.reads.count == 3 && clock.sleeping == 1 }
        XCTAssertEqual(run.reads, [.zero, .seconds(15), .seconds(30)])
        XCTAssertEqual(run.events, ["foreground", "waiting 3", "waiting 3", "waiting 3"])
    }

    @MainActor
    func testPollingStopsInTheBackgroundAndResumesInTheForeground() async {
        let clock = ManualClock()
        let foreground = AppForeground(isForeground: true, clock: clock.clock)
        let run = start(foreground, clock) { _ in third }
        defer { run.stop() }
        await untilAsleep(clock)
        clock.advance(by: .seconds(15))
        await eventually("the second read") { run.reads.count == 2 && clock.sleeping == 1 }
        clock.advance(by: .seconds(5))

        foreground.set(false)
        await eventually("the polling waits for the foreground") { run.events.last == "background" && clock.sleeping == 0 }
        clock.advance(by: .seconds(80))
        await letOthersRun()
        XCTAssertEqual(run.reads, [.zero, .seconds(15)], "no request in the background")

        foreground.set(true)
        await eventually("the read on return") { run.reads.count == 3 && clock.sleeping == 1 }
        XCTAssertEqual(run.reads, [.zero, .seconds(15), .seconds(100)], "back in the foreground, it reads at once")
        clock.advance(by: .seconds(15))
        await eventually("the next read") { run.reads.count == 4 && clock.sleeping == 1 }
        XCTAssertEqual(run.reads, [.zero, .seconds(15), .seconds(100), .seconds(115)])
        XCTAssertEqual(run.events, ["foreground", "waiting 3", "waiting 3", "background", "foreground", "waiting 3", "waiting 3"])
        XCTAssertEqual(run.stamps, [.zero, .seconds(20), .seconds(100)], "each change with the time it happened")
    }

    /// iOS suspends the app in the background, so a read under way when the app leaves ends only
    /// after the return. The trip is still reported, after the read, with its times.
    @MainActor
    func testATripToTheBackgroundDuringAReadIsReportedAfterTheRead() async {
        let clock = ManualClock()
        let foreground = AppForeground(isForeground: true, clock: clock.clock)
        let held = HeldRead()
        let run = start(foreground, clock) { read in
            if read == 1 {
                await held.wait()
            }
            return third
        }
        defer { run.stop() }
        await untilAsleep(clock)
        clock.advance(by: .seconds(15))
        await eventually("the second read is under way") { run.reads.count == 2 }

        foreground.set(false)
        clock.advance(by: .seconds(121))
        foreground.set(true)
        held.open()

        await eventually("the read on return") { run.reads.count == 3 && clock.sleeping == 1 }
        XCTAssertEqual(run.events, ["foreground", "waiting 3", "waiting 3", "background", "foreground", "waiting 3"])
        XCTAssertEqual(run.stamps, [.zero, .seconds(15), .seconds(136)])
        XCTAssertEqual(run.reads, [.zero, .seconds(15), .seconds(136)], "the last read was long ago: the next one at once")
    }

    func testTheForegroundEventsOfEachChange() {
        func changes(_ events: [PollEvent]) -> [String] {
            events.map { event in
                guard case .foreground(let inForeground, let time) = event else {
                    return "not a foreground event"
                }
                return "\(inForeground ? "foreground" : "background") at \(time)"
            }
        }
        let now = Duration.seconds(50)
        let start = ForegroundState(inForeground: true, changes: 0)
        XCTAssertEqual(changes(foregroundEvents(start, since: nil, now: now)), ["foreground at \(now)"], "the first look")
        XCTAssertEqual(changes(foregroundEvents(start, since: start, now: now)), [], "no change")

        let away = ForegroundState(inForeground: false, changes: 1, backgroundedAt: .seconds(10))
        XCTAssertEqual(changes(foregroundEvents(away, since: start, now: now)), ["background at \(Duration.seconds(10))"])

        let back = ForegroundState(inForeground: true, changes: 2, backgroundedAt: .seconds(10), foregroundedAt: .seconds(40))
        XCTAssertEqual(
            changes(foregroundEvents(back, since: start, now: now)),
            ["background at \(Duration.seconds(10))", "foreground at \(Duration.seconds(40))"],
            "a trip there and back between two looks"
        )
        let awayAgain = ForegroundState(inForeground: false, changes: 3, backgroundedAt: .seconds(45), foregroundedAt: .seconds(40))
        XCTAssertEqual(
            changes(foregroundEvents(awayAgain, since: away, now: now)),
            ["foreground at \(Duration.seconds(40))", "background at \(Duration.seconds(45))"],
            "a moment back in the foreground between two looks"
        )
    }

    @MainActor
    func testAShortTripToTheBackgroundKeepsThe15SecondRhythm() async {
        let clock = ManualClock()
        let foreground = AppForeground(isForeground: true, clock: clock.clock)
        let run = start(foreground, clock) { _ in third }
        defer { run.stop() }
        await untilAsleep(clock)
        clock.advance(by: .seconds(5))
        foreground.set(false)
        await eventually("the polling waits for the foreground") { run.events.last == "background" && clock.sleeping == 0 }
        clock.advance(by: .seconds(5))
        foreground.set(true)
        await eventually("the polling sleeps until the 15 s mark") { run.events.last == "foreground" && clock.sleeping == 1 }
        XCTAssertEqual(run.reads, [.zero], "no extra request on return")

        clock.advance(by: .seconds(5))
        await eventually("the read at 15 s") { run.reads.count == 2 }
        XCTAssertEqual(run.reads, [.zero, .seconds(15)])
    }

    @MainActor
    func testStartingInTheBackgroundWaitsForTheForeground() async {
        let clock = ManualClock()
        let foreground = AppForeground(isForeground: false, clock: clock.clock)
        let run = start(foreground, clock) { _ in third }
        defer { run.stop() }
        await eventually("the polling reports the background") { run.events == ["background"] }
        clock.advance(by: .seconds(60))
        await letOthersRun()
        XCTAssertEqual(run.reads, [])

        foreground.set(true)
        await eventually("the first read") { run.reads.count == 1 && clock.sleeping == 1 }
        XCTAssertEqual(run.reads, [.seconds(60)])
        XCTAssertEqual(run.events, ["background", "foreground", "waiting 3"])
    }

    @MainActor
    func testAFinalStatusEndsThePolling() async {
        for ending in [WaitingRoomStatus.allocated, .timedOut, .cancelled] {
            let clock = ManualClock()
            let run = start(AppForeground(isForeground: true, clock: clock.clock), clock) { read in read == 0 ? third : ending }
            defer { run.stop() }
            await untilAsleep(clock)
            clock.advance(by: .seconds(15))
            await eventually("\(ending): the polling ended") { run.finished }
            clock.advance(by: .seconds(60))
            await letOthersRun()
            XCTAssertEqual(run.reads, [.zero, .seconds(15)], "\(ending): two reads, then none")
            XCTAssertEqual(clock.sleeping, 0, "\(ending): nothing waits for a next read")
            XCTAssertEqual(run.events.last, describe(.status(ending)))
        }
    }

    @MainActor
    func testAPassingFailureIsReportedAndPollingGoesOn() async {
        let passing: [RxError] = [
            .network(underlying: URLError(.notConnectedToInternet)),
            .timeout,
            .server(status: 503),
            .rateLimited(retryAfter: nil),
            // The API's fixed answer for a failure of its own: a status read has no input that can be wrong.
            .validation(fields: [:], messages: ["Bad request"]),
            // An answer the SDK cannot read: the API answered, so the entry keeps its place.
            .server(status: 200),
        ]
        for failure in passing {
            let clock = ManualClock()
            let run = start(AppForeground(isForeground: true, clock: clock.clock), clock) { read in
                if read == 0 {
                    throw failure
                }
                return third
            }
            defer { run.stop() }
            await untilAsleep(clock)
            clock.advance(by: .seconds(15))
            await eventually("\(errorCase(failure)): read again after 15 s") { run.reads.count == 2 && clock.sleeping == 1 }
            XCTAssertEqual(run.events, ["foreground", "failed \(errorCase(failure))", "waiting 3"])
            XCTAssertNil(run.failure)
        }
    }

    @MainActor
    func testALastingFailureEndsThePollingWithTheError() async {
        let lasting: [RxError] = [
            .notFound,
            .validation(fields: [:], messages: ["Invalid queue"]),
            .validation(fields: ["queue_uid": ["Bad request"]], messages: []),
            .unauthorized(code: nil),
        ]
        for failure in lasting {
            let clock = ManualClock()
            let run = start(AppForeground(isForeground: true, clock: clock.clock), clock) { _ in throw failure }
            defer { run.stop() }
            await eventually("\(failure): the polling ended") { run.failure != nil }
            clock.advance(by: .seconds(60))
            await letOthersRun()
            XCTAssertEqual(run.reads, [.zero], "\(failure): one read")
            guard let ended = run.failure as? RxError else {
                return XCTFail("ends with \(failure), not \(String(describing: run.failure))")
            }
            XCTAssertEqual(fixtureJSON(ended), fixtureJSON(failure))
        }
    }

    @MainActor
    func testWithoutReadAtOnceTheFirstReadWaitsForTheInterval() async {
        let clock = ManualClock()
        let run = start(AppForeground(isForeground: true, clock: clock.clock), clock, readAtOnce: false) { _ in third }
        defer { run.stop() }
        await untilAsleep(clock)
        XCTAssertEqual(run.reads, [])
        clock.advance(by: .seconds(15))
        await eventually("the first read") { run.reads.count == 1 }
        XCTAssertEqual(run.reads, [.seconds(15)])
    }

    @MainActor
    func testCancellingThePollingStopsItsReads() async {
        let clock = ManualClock()
        let run = start(AppForeground(isForeground: true, clock: clock.clock), clock) { _ in third }
        defer { run.stop() }
        await untilAsleep(clock)
        run.stop()
        await eventually("the polling stopped") { run.failure is CancellationError && clock.sleeping == 0 }
        clock.advance(by: .seconds(60))
        await letOthersRun()
        XCTAssertEqual(run.reads, [.zero])
    }

    @MainActor
    /// The clock must go on while the device sleeps: `ContinuousClock`, not `SuspendingClock`, for
    /// the app's foreground (which stamps the time away) and so for every client of `rx.waitingRoom`
    /// (which polls on the foreground's clock).
    func testTheWaitingRoomCountsOnTheContinuousClock() async throws {
        let continuous = ObjectIdentifier(ContinuousClock.self)
        XCTAssertEqual(WaitingRoomClock.continuous.source, continuous)
        XCTAssertEqual(AppForeground.shared.clock.source, continuous)
        XCTAssertEqual(stubbedRxScale().waitingRoom.clock.source, continuous)
        XCTAssertNotEqual(WaitingRoomClock.counting(on: SuspendingClock()).source, continuous, "the check tells the clocks apart")

        XCTAssertEqual(WaitingRoomClient.pollInterval, .seconds(15))
        let clock = WaitingRoomClock.continuous
        let before = clock.now()
        try await clock.sleep(.milliseconds(20))
        XCTAssertGreaterThanOrEqual(clock.now() - before, .milliseconds(20))
    }

    /// The app's own foreground: it reads the app's state on `start()`, then follows the app's
    /// background and foreground notifications, each stamped on its clock; a second `start()` adds
    /// nothing.
    @MainActor
    func testFollowingTheAppReadsItsStateThenFollowsItsNotifications() {
        #if canImport(UIKit)
        let center = NotificationCenter()
        let clock = ManualClock()
        var stateReads = 0
        let foreground = AppForeground(
            isForeground: true,
            clock: clock.clock,
            following: AppForeground.AppSource(center: center, inForeground: {
                stateReads += 1
                return false
            })
        )
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertTrue(foreground.isForeground, "nothing is followed before start()")
        XCTAssertEqual(foreground.observerCount, 0)

        clock.advance(by: .seconds(1))
        foreground.start()
        XCTAssertEqual(stateReads, 1)
        XCTAssertEqual(foreground.state, ForegroundState(inForeground: false, changes: 1, backgroundedAt: .seconds(1)))
        XCTAssertEqual(foreground.observerCount, 2)

        clock.advance(by: .seconds(2))
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertEqual(
            foreground.state,
            ForegroundState(inForeground: true, changes: 2, backgroundedAt: .seconds(1), foregroundedAt: .seconds(3))
        )
        clock.advance(by: .seconds(4))
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(
            foreground.state,
            ForegroundState(inForeground: false, changes: 3, backgroundedAt: .seconds(7), foregroundedAt: .seconds(3))
        )
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(foreground.state.changes, 3, "the same state again is no change")

        foreground.start()
        XCTAssertEqual(stateReads, 1, "started once")
        XCTAssertEqual(foreground.observerCount, 2, "no second pair of observers")
        #endif
    }

    @MainActor
    func testAnAppThatStartsInTheForegroundStaysThere() {
        let clock = ManualClock()
        let foreground = AppForeground(
            isForeground: true,
            clock: clock.clock,
            following: AppForeground.AppSource(center: NotificationCenter(), inForeground: { true })
        )
        foreground.start()
        XCTAssertEqual(foreground.state, ForegroundState(inForeground: true, changes: 0))
    }

    @MainActor
    func testAnInstanceThatDoesNotFollowTheAppIgnoresStart() {
        let foreground = AppForeground(isForeground: false, clock: ManualClock().clock)
        foreground.start()
        XCTAssertEqual(foreground.observerCount, 0)
        XCTAssertFalse(foreground.isForeground)
    }
}

/// A read the test lets answer when it wants.
private final class HeldRead: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var waiting: CheckedContinuation<Void, Never>?

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.lock.lock()
            if self.opened {
                self.lock.unlock()
                continuation.resume()
                return
            }
            self.waiting = continuation
            self.lock.unlock()
        }
    }

    func open() {
        lock.lock()
        opened = true
        let waiting = self.waiting
        self.waiting = nil
        lock.unlock()
        waiting?.resume()
    }
}

/// `updates` against a server: the statuses in order with the Queue credential, and the end after a
/// final one or an error that does not pass.
final class WaitingRoomUpdatesTests: XCTestCase {
    @MainActor
    func testUpdatesReadTheStatusWithTheQueueCredentialUntilAFinalStatus() async throws {
        let server = WaitingRoomServer(routes: [statusRoute: [
            statusJSON("WAITING", position: 2, waitMinutes: 15, doctors: 1),
            statusJSON("WAITING", position: 1, waitMinutes: 0, doctors: 1),
            statusJSON("ALLOCATED"),
        ]])
        server.start()
        defer { server.stop() }
        let clock = ManualClock()
        let client = stubbedWaitingRoom(stubbedRxScale(), clock: clock)
        let updates = client.updates(WaitingRoomEntry(queueUid: testQueue))

        let statuses = Recorded<WaitingRoomStatus>()
        let reading = Task {
            for try await status in updates {
                statuses.append(status)
            }
        }
        await eventually("the first status") { statuses.values.count == 1 && clock.sleeping == 1 }
        clock.advance(by: .seconds(15))
        await eventually("the second status") { statuses.values.count == 2 && clock.sleeping == 1 }
        clock.advance(by: .seconds(15))
        try await reading.value

        XCTAssertEqual(statuses.values, [
            .waiting(position: 2, estimatedWaitMinutes: 15, doctorsOnline: 1),
            .waiting(position: 1, estimatedWaitMinutes: 0, doctorsOnline: 1),
            .allocated,
        ])
        XCTAssertEqual(server.requests.map { $0.route }, [statusRoute, statusRoute, statusRoute])
        XCTAssertEqual(Set(server.requests.map { $0.header("Authorization") }), ["Queue queue-0001"])
    }

    /// As a cold stream: nothing is read before the iteration starts.
    @MainActor
    func testReadingStartsOnTheFirstIteration() async throws {
        let server = WaitingRoomServer(routes: [statusRoute: [statusJSON("WAITING", position: 3, waitMinutes: 30, doctors: 2)]])
        server.start()
        defer { server.stop() }
        let updates = stubbedWaitingRoom(stubbedRxScale()).updates(WaitingRoomEntry(queueUid: testQueue))

        await letOthersRun()
        XCTAssertEqual(server.count(statusRoute), 0, "nothing is read before the iteration")

        var iterator = updates.makeAsyncIterator()
        let first = try await iterator.next()
        XCTAssertEqual(first, .waiting(position: 3, estimatedWaitMinutes: 30, doctorsOnline: 2))
        XCTAssertEqual(server.count(statusRoute), 1)
    }

    /// The app keeps the sequence (in a property, say) and stops listening: breaking out of the
    /// loop drops its iterator, which ends the reads although the sequence lives on.
    @MainActor
    func testBreakingOutOfTheLoopStopsTheReads() async throws {
        let server = WaitingRoomServer(routes: [statusRoute: [
            statusJSON("WAITING", position: 3, waitMinutes: 30, doctors: 2),
            statusJSON("WAITING", position: 2, waitMinutes: 15, doctors: 2),
        ]])
        server.start()
        defer { server.stop() }
        let clock = ManualClock()
        let updates = stubbedWaitingRoom(stubbedRxScale(), clock: clock).updates(WaitingRoomEntry(queueUid: testQueue))

        for try await status in updates {
            XCTAssertEqual(status, .waiting(position: 3, estimatedWaitMinutes: 30, doctorsOnline: 2))
            await eventually("the polling waits for the next read") { clock.sleeping == 1 }
            break
        }
        await eventually("the polling stops waiting") { clock.sleeping == 0 }
        clock.advance(by: .seconds(60))
        await letOthersRun()
        XCTAssertEqual(server.count(statusRoute), 1, "no read after the loop ended")
        withExtendedLifetime(updates) {}
    }

    @MainActor
    func testAReaderThatFallsBehindGetsTheNewestStatus() async throws {
        let server = WaitingRoomServer(routes: [statusRoute: [
            statusJSON("WAITING", position: 3, waitMinutes: 30, doctors: 2),
            statusJSON("WAITING", position: 2, waitMinutes: 15, doctors: 2),
            statusJSON("WAITING", position: 1, waitMinutes: 0, doctors: 2),
        ]])
        server.start()
        defer { server.stop() }
        let clock = ManualClock()
        let updates = stubbedWaitingRoom(stubbedRxScale(), clock: clock).updates(WaitingRoomEntry(queueUid: testQueue))
        var iterator = updates.makeAsyncIterator()
        let first = try await iterator.next()
        XCTAssertEqual(first, .waiting(position: 3, estimatedWaitMinutes: 30, doctorsOnline: 2))

        await eventually("the polling sleeps") { clock.sleeping == 1 }
        clock.advance(by: .seconds(15))
        await eventually("the second read, not taken") { server.count(statusRoute) == 2 && clock.sleeping == 1 }
        clock.advance(by: .seconds(15))
        await eventually("the third read, not taken") { server.count(statusRoute) == 3 && clock.sleeping == 1 }

        let newest = try await iterator.next()
        XCTAssertEqual(newest, .waiting(position: 1, estimatedWaitMinutes: 0, doctorsOnline: 2), "not the backlog")
    }

    @MainActor
    func testUpdatesEndWithAnErrorThatDoesNotPass() async {
        let server = WaitingRoomServer(routes: [statusRoute: [.json("{\"error\":\"Resource not found\"}", status: 404)]])
        server.start()
        defer { server.stop() }
        let updates = stubbedWaitingRoom(stubbedRxScale()).updates(WaitingRoomEntry(queueUid: testQueue))

        do {
            for try await status in updates {
                XCTFail("no status: \(status)")
            }
            XCTFail("the updates end with the error")
        } catch {
            guard case .notFound? = error as? RxError else {
                return XCTFail("notFound, not \(error)")
            }
        }
    }
}
