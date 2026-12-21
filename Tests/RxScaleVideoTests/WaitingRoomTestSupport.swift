import Foundation
import XCTest
@_spi(RxScaleInternal) import RxScaleCore
@testable import RxScaleVideo

let waitingRoomBaseURL = URL(string: "https://api.example.com")!
let testQueue = "queue-0001"
let testVideoRoom = "wr-0123456789abcdef"
let statusRoute = "GET /v1/patient/waiting-room/queue-0001/status"
let videoTokenRoute = "GET /v1/patient/waiting-room/queue-0001/video-token"
let leaveRoute = "DELETE /v1/patient/waiting-room/queue-0001"
let phoneRoute = "GET /v1/patient/waiting-room/queue-0001/phone"
let setPhoneRoute = "PUT /v1/patient/waiting-room/queue-0001/phone"
let sdkConfigRoute = "GET /v1/patient/sdk-config"
let titleRoute = "GET /v1/patient/meeting-rooms/wr-0123456789abcdef/display-title"

/// The status route's answer in the server's shape.
func statusJSON(_ status: String, position: Int = 0, waitMinutes: Int = 0, doctors: Int = 1) -> StubAnswer {
    .json(
        "{\"queue_uid\":\"queue-0001\",\"status\":\"\(status)\",\"position\":\(position),"
            + "\"estimated_wait_minutes\":\(waitMinutes),\"any_doctors_online\":\(doctors > 0),"
            + "\"online_doctor_count\":\(doctors),\"video_room_id\":null,\"allocated_at\":null}"
    )
}

/// The phone route's answer: the masked number on file, or none.
func phoneJSON(_ masked: String?) -> StubAnswer {
    .json("{\"has_phone\":\(masked != nil),\"phone_masked\":\"\(masked ?? "")\"}")
}

/// An `RxScale` on the example host whose requests reach only the current `WaitingRoomServer`;
/// retries do not wait.
func stubbedRxScale(logger: RxLogger? = nil) -> RxScale {
    RxScale(
        configuration: RxScaleConfiguration(environment: .custom(waitingRoomBaseURL), logger: logger),
        protocolClasses: [WaitingRoomStubProtocol.self],
        sleep: { _ in }
    )
}

/// A waiting-room client of `rx` on the test's foreground, and on its clock.
func stubbedWaitingRoom(_ rx: RxScale, foreground: AppForeground) -> WaitingRoomClient {
    WaitingRoomClient(http: rx.http, joinPayloads: rx.joinPayloads, foreground: foreground)
}

/// A waiting-room client of `rx` in the foreground, on `clock`.
func stubbedWaitingRoom(_ rx: RxScale, clock: ManualClock = ManualClock()) -> WaitingRoomClient {
    stubbedWaitingRoom(rx, foreground: AppForeground(isForeground: true, clock: clock.clock))
}

/// A clock that moves only when the test moves it. Whoever sleeps on it wakes when `advance(by:)`
/// reaches their deadline, or with `CancellationError` when their task is cancelled.
final class ManualClock: @unchecked Sendable {
    private struct Sleeper {
        let deadline: Duration
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var current: Duration = .zero
    private var sleepers: [UUID: Sleeper] = [:]

    var clock: WaitingRoomClock {
        WaitingRoomClock(
            now: { self.now },
            sleep: { duration in try await self.sleep(for: duration) }
        )
    }

    var now: Duration {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    /// How many are asleep on the clock now.
    var sleeping: Int {
        lock.lock()
        defer { lock.unlock() }
        return sleepers.count
    }

    func advance(by duration: Duration) {
        lock.lock()
        current += duration
        let now = current
        let due = sleepers.filter { $0.value.deadline <= now }
        for id in due.keys {
            sleepers.removeValue(forKey: id)
        }
        lock.unlock()
        for sleeper in due.values {
            sleeper.continuation.resume()
        }
    }

    func sleep(for duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.lock.lock()
                if Task.isCancelled {
                    self.lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let deadline = self.current + duration
                if deadline <= self.current {
                    self.lock.unlock()
                    continuation.resume()
                    return
                }
                self.sleepers[id] = Sleeper(deadline: deadline, continuation: continuation)
                self.lock.unlock()
            }
        } onCancel: {
            self.lock.lock()
            let sleeper = self.sleepers.removeValue(forKey: id)
            self.lock.unlock()
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }
}

/// Waits, a few milliseconds at a time, until `condition` holds; fails after `timeout` seconds.
/// The work it waits for runs on other threads (the URL loading) or on the main actor between the
/// checks.
@MainActor
func eventually(
    _ what: String,
    timeout: TimeInterval = 10,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() {
            return
        }
        try? await Task.sleep(nanoseconds: 2_000_000)
    }
    if condition() {
        return
    }
    XCTFail("timed out waiting until \(what)", file: file, line: line)
}

/// Lets other work run for `seconds`: for checks that something did not happen.
@MainActor
func letOthersRun(seconds: TimeInterval = 0.2) async {
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
}

/// The name of a waiting-room event, as the demo apps name them; `failed_<case>` for a failure.
func eventName(_ event: RxWaitingRoomEvent) -> String {
    switch event {
    case .allocated:
        return "allocated"
    case .video(let video):
        switch video {
        case .joined:
            return "video_joined"
        case .left:
            return "video_left"
        case .failed(let failure):
            return "video_failed_\(failure)"
        }
    case .timedOut:
        return "timed_out"
    case .cancelled:
        return "cancelled"
    case .left:
        return "left"
    case .failed(let error):
        return "failed_\(errorCase(error))"
    case .rejoinRequested:
        return "rejoin_requested"
    }
}

/// The case name of `error`, as the fixtures write it.
func errorCase(_ error: RxError) -> String {
    switch error {
    case .network:
        return "network"
    case .timeout:
        return "timeout"
    case .rateLimited:
        return "rateLimited"
    case .notFound:
        return "notFound"
    case .validation:
        return "validation"
    case .conflict:
        return "conflict"
    case .paymentRequired:
        return "paymentRequired"
    case .server:
        return "server"
    case .unauthorized:
        return "unauthorized"
    case .featureUnavailable:
        return "featureUnavailable"
    case .tokenProvider:
        return "tokenProvider"
    }
}

/// The language bundles of the video module, for literal texts in English and German.
func languageBundle(_ code: String) throws -> Bundle {
    let path = try XCTUnwrap(videoBundle.path(forResource: code, ofType: "lproj"), "\(code).lproj is in the bundle")
    return try XCTUnwrap(Bundle(path: path))
}
