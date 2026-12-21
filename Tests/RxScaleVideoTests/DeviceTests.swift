import AVFoundation
import Network
import XCTest
@testable import RxScaleVideo

/// How the screen reads the device: the network path and the camera and microphone access.
final class DeviceTests: XCTestCase {
    func testAPathThatCanBeUsedIsOnline() {
        XCTAssertTrue(isOnline(.satisfied))
    }

    func testAPathThatCannotBeUsedIsOffline() {
        XCTAssertFalse(isOnline(.unsatisfied))
        XCTAssertFalse(isOnline(.requiresConnection), "a connection that must first be set up is not there yet")
    }

    func testReadsTheCameraAndMicrophoneAccess() {
        XCTAssertEqual(CallMedia.camera.mediaType, .video)
        XCTAssertEqual(CallMedia.microphone.mediaType, .audio)
        XCTAssertEqual(mediaAccess(.authorized), .granted)
        XCTAssertEqual(mediaAccess(.notDetermined), .undetermined)
        XCTAssertEqual(mediaAccess(.denied), .denied)
        XCTAssertEqual(mediaAccess(.restricted), .denied, "a restricted device cannot be allowed by the patient either")
    }

    func testAsksOnlyWhileTheAnswerIsOpen() async {
        let asked = AskCounter()
        let granted = await resolvedAccess(.granted) { await asked.ask(answer: false) }
        let denied = await resolvedAccess(.denied) { await asked.ask(answer: true) }
        XCTAssertTrue(granted)
        XCTAssertFalse(denied)
        let calls = await asked.count
        XCTAssertEqual(calls, 0, "iOS asks only once; after that the answer is in the settings")

        let answered = await resolvedAccess(.undetermined) { await asked.ask(answer: true) }
        XCTAssertTrue(answered)
        let callsAfter = await asked.count
        XCTAssertEqual(callsAfter, 1)
    }

    func testTheConnectionCheckAnswers() async {
        // The real path monitor answers with the path it finds; the test needs only an answer.
        _ = await currentlyOnline()
    }

    func testTheConnectionCheckTakesTheMonitorsFirstReportAndStopsIt() async {
        let online = FakePathMonitor(reports: [.satisfied, .unsatisfied])
        let onlineCheck = await checkConnection(monitor: online, timeout: 5)
        XCTAssertEqual(onlineCheck, .online)
        XCTAssertEqual(online.cancels, 1)

        let offline = FakePathMonitor(reports: [.requiresConnection])
        let offlineCheck = await checkConnection(monitor: offline, timeout: 5)
        XCTAssertEqual(offlineCheck, .offline)
        XCTAssertEqual(offline.cancels, 1)
    }

    /// A monitor that never reports must not keep "Join call" disabled: the check gives up after
    /// its time limit, stops the monitor, and a late report changes nothing.
    func testAMonitorThatNeverReportsEndsTheCheckAfterItsTimeLimit() async {
        let silent = FakePathMonitor(reports: [])
        let started = Date()
        let check = await checkConnection(monitor: silent, timeout: 0.2)
        let waited = Date().timeIntervalSince(started)

        XCTAssertEqual(check, .noAnswer)
        XCTAssertGreaterThanOrEqual(waited, 0.15)
        XCTAssertLessThan(waited, 2, "the check returns at its time limit")
        XCTAssertEqual(silent.cancels, 1)
        silent.report(.unsatisfied)
        XCTAssertEqual(silent.cancels, 1, "a report after the time limit is ignored")
    }

    func testTheCheckWaitsAtMostThreeSeconds() {
        XCTAssertEqual(connectionCheckTimeout, 3)
    }

    /// No answer does not hold the patient back; only a path that cannot carry the call does.
    func testOnlyAnAnsweredOfflinePathRefusesTheCall() {
        XCTAssertTrue(allowsCall(.online))
        XCTAssertTrue(allowsCall(.noAnswer))
        XCTAssertFalse(allowsCall(.offline))
    }
}

/// A path monitor that reports `reports` when it starts, and records how often it was stopped.
private final class FakePathMonitor: PathMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private let reports: [NWPath.Status]
    private var onStatus: (@Sendable (NWPath.Status) -> Void)?
    private var cancelCount = 0

    init(reports: [NWPath.Status]) {
        self.reports = reports
    }

    var cancels: Int {
        lock.lock()
        defer { lock.unlock() }
        return cancelCount
    }

    func start(queue: DispatchQueue, onStatus: @escaping @Sendable (NWPath.Status) -> Void) {
        lock.lock()
        self.onStatus = onStatus
        lock.unlock()
        for status in reports {
            queue.async { onStatus(status) }
        }
    }

    func cancel() {
        lock.lock()
        cancelCount += 1
        lock.unlock()
    }

    /// A report after the check ended.
    func report(_ status: NWPath.Status) {
        lock.lock()
        let onStatus = self.onStatus
        lock.unlock()
        onStatus?(status)
    }
}

private actor AskCounter {
    private(set) var count = 0

    func ask(answer: Bool) -> Bool {
        count += 1
        return answer
    }
}
