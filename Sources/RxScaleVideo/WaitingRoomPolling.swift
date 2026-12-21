import Foundation
@_spi(RxScaleInternal) import RxScaleCore
#if canImport(UIKit)
import UIKit
#endif

/// The clock of the waiting room: the 15 s between status reads, and the screen's time away. It
/// goes on while the device sleeps, so that after the phone was locked the time away counts in
/// full and the first read on return comes at once.
struct WaitingRoomClock: Sendable {
    /// The time since an arbitrary start.
    var now: @Sendable () -> Duration

    /// Waits for the duration; throws `CancellationError` when the task is cancelled.
    var sleep: @Sendable (Duration) async throws -> Void

    /// The system clock it counts on, by its type; `nil` for a clock made of closures (tests).
    var source: ObjectIdentifier? = nil
}

extension WaitingRoomClock {
    /// The time on `clock`, counted from now.
    static func counting<C: Clock>(on clock: C) -> WaitingRoomClock where C.Duration == Swift.Duration {
        let start = clock.now
        return WaitingRoomClock(
            now: { start.duration(to: clock.now) },
            sleep: { duration in try await clock.sleep(until: clock.now.advanced(by: duration), tolerance: nil) },
            source: ObjectIdentifier(C.self)
        )
    }

    /// The system's `ContinuousClock`, which goes on while the device sleeps. (`SuspendingClock`
    /// stops: it would count only the seconds the device was awake.)
    static let continuous: WaitingRoomClock = counting(on: ContinuousClock())
}

/// Where the app is, as `AppForeground` last saw it.
struct ForegroundState: Equatable, Sendable {
    var inForeground: Bool

    /// How many times the app went between the foreground and the background.
    var changes: Int

    /// When the app last went to the background, and last came back, on the waiting room's clock;
    /// `nil` before the first time.
    var backgroundedAt: Duration?
    var foregroundedAt: Duration?
}

/// Whether the app is in the foreground, as the waiting room's polling sees it, when it last changed
/// (on the waiting room's clock), and a wait for a change.
///
/// `shared` follows the app: it starts as in the foreground, and `start()` (called before the first
/// read) reads the app's state and follows `UIApplication`'s background and foreground
/// notifications. Those are about the app, not one of its scenes, so another screen of the app does
/// not stop the polling. Other instances change only through `set(_:)`.
final class AppForeground: @unchecked Sendable {
    private struct Waiter {
        let inForeground: Bool
        let continuation: CheckedContinuation<Void, Error>
    }

    /// Where the app's own state comes from: its notifications, and the state when it starts.
    struct AppSource {
        let center: NotificationCenter
        let inForeground: @MainActor () -> Bool
    }

    /// The app's own state, for every waiting-room client.
    static let shared: AppForeground = {
        #if canImport(UIKit)
        let source = AppSource(center: .default, inForeground: { UIApplication.shared.applicationState != .background })
        #else
        let source = AppSource(center: .default, inForeground: { true })
        #endif
        return AppForeground(isForeground: true, clock: .continuous, following: source)
    }()

    /// The clock that stamps each change: the one the polling and the screen count on.
    let clock: WaitingRoomClock

    private let lock = NSLock()
    private var current: ForegroundState
    private var waiters: [UUID: Waiter] = [:]
    private let app: AppSource?
    private var observers: [NSObjectProtocol] = []

    /// An instance that changes only through `set(_:)`.
    init(isForeground: Bool, clock: WaitingRoomClock) {
        self.current = ForegroundState(inForeground: isForeground, changes: 0)
        self.clock = clock
        self.app = nil
    }

    /// An instance that follows `app` once `start()` was called.
    init(isForeground: Bool, clock: WaitingRoomClock, following app: AppSource) {
        self.current = ForegroundState(inForeground: isForeground, changes: 0)
        self.clock = clock
        self.app = app
    }

    var isForeground: Bool {
        state.inForeground
    }

    var state: ForegroundState {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    /// How many notification observers it has: two once it follows the app.
    var observerCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return observers.count
    }

    /// The app went to the foreground (`true`) or to the background: stamps the change on the clock
    /// and wakes whoever waits for it. The same state again changes nothing.
    func set(_ inForeground: Bool) {
        let now = clock.now()
        lock.lock()
        guard current.inForeground != inForeground else {
            lock.unlock()
            return
        }
        current.inForeground = inForeground
        current.changes += 1
        if inForeground {
            current.foregroundedAt = now
        } else {
            current.backgroundedAt = now
        }
        let woken = waiters.filter { $0.value.inForeground == inForeground }
        for id in woken.keys {
            waiters.removeValue(forKey: id)
        }
        lock.unlock()
        for waiter in woken.values {
            waiter.continuation.resume()
        }
    }

    /// Returns once the app is in the foreground (`inForeground`) or in the background, at once when
    /// it already is; throws `CancellationError` when the task is cancelled.
    func wait(until inForeground: Bool) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.lock.lock()
                if Task.isCancelled {
                    self.lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if self.current.inForeground == inForeground {
                    self.lock.unlock()
                    continuation.resume()
                    return
                }
                self.waiters[id] = Waiter(inForeground: inForeground, continuation: continuation)
                self.lock.unlock()
            }
        } onCancel: {
            self.lock.lock()
            let waiter = self.waiters.removeValue(forKey: id)
            self.lock.unlock()
            waiter?.continuation.resume(throwing: CancellationError())
        }
    }

    /// For an instance that follows the app, the first time: reads the app's state and follows its
    /// notifications from then on. Both happen on the main actor, where the app posts the
    /// notifications, so none comes between the two. Nothing for the other instances, and nothing
    /// the second time.
    @MainActor
    func start() {
        guard let app = app, observerCount == 0 else {
            return
        }
        set(app.inForeground())
        #if canImport(UIKit)
        // The observers are never removed: `shared` follows the app for the life of the process,
        // and `start()` adds them once.
        let background = app.center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.set(false)
        }
        let foreground = app.center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.set(true)
        }
        lock.lock()
        observers.append(contentsOf: [background, foreground])
        lock.unlock()
        #endif
    }
}

/// What the status polling sees, in order.
enum PollEvent: Sendable {
    /// The app came to the foreground (`true`) or went to the background, `at` that time on the
    /// waiting room's clock; the first event says where the app is.
    case foreground(Bool, at: Duration)

    case status(WaitingRoomStatus)

    /// A read failed with an error that can pass (`passesStatusRead`); the next read follows after
    /// the interval.
    case failed(RxError)
}

/// Whether a failed status read lets the wait go on: the reads' rule (`isPassingRead`), and an
/// answer the SDK cannot read (`.server` with a `2xx` status) too. The API answered that read, so
/// the entry keeps its place.
func passesStatusRead(_ error: RxError) -> Bool {
    if case .server = error {
        return true
    }
    return error.isPassingRead
}

/// Reads the status with `fetch` at once (after `interval` when not `readAtOnce`) and then every
/// `interval` while the app is in the foreground, and not at all while it is in the background.
/// Back in the foreground it reads at once when `interval` has passed since the last read, else
/// when it has. It returns after a final status. A failure that can pass is reported and the next
/// read follows after `interval`; any other failure is thrown, and so is the task's cancellation.
///
/// It reports each change of the foreground with the time it happened, also a trip to the
/// background and back while a read was under way: iOS suspends the app in the background, so
/// such a read ends only after the return.
///
/// It counts on `foreground`'s clock, which stamps the changes of the foreground.
func pollStatus(
    foreground: AppForeground,
    interval: Duration,
    readAtOnce: Bool = true,
    emit: @Sendable (PollEvent) -> Void,
    fetch: @Sendable () async throws -> WaitingRoomStatus
) async throws {
    let clock = foreground.clock
    var reported: ForegroundState?
    var lastRead: Duration? = readAtOnce ? nil : clock.now()
    while true {
        try Task.checkCancellation()
        let state = foreground.state
        for event in foregroundEvents(state, since: reported, now: clock.now()) {
            emit(event)
        }
        reported = state
        if !state.inForeground {
            try await foreground.wait(until: true)
            continue
        }
        if let last = lastRead {
            let wait = interval - (clock.now() - last)
            if wait > .zero {
                // Until the next read is due, or until the app goes to the background.
                let backgrounded = try await backgroundedBefore(wait, foreground: foreground, clock: clock)
                if backgrounded {
                    continue
                }
            }
        }
        lastRead = clock.now()
        let status: WaitingRoomStatus
        do {
            status = try await fetch()
        } catch let error as RxError where passesStatusRead(error) {
            emit(.failed(error))
            continue
        }
        emit(.status(status))
        if status.isFinal {
            return
        }
    }
}

/// The foreground events for `state`, after the loop reported `reported` (`nil`: nothing yet): the
/// first state, a change, or a trip there and back that happened between two looks, each with the
/// time it happened (`now` when the change has no time).
func foregroundEvents(_ state: ForegroundState, since reported: ForegroundState?, now: Duration) -> [PollEvent] {
    let away = PollEvent.foreground(false, at: state.backgroundedAt ?? now)
    let back = PollEvent.foreground(true, at: state.foregroundedAt ?? now)
    guard let reported = reported else {
        return [state.inForeground ? back : away]
    }
    if state.changes == reported.changes {
        return []
    }
    if state.inForeground != reported.inForeground {
        return [state.inForeground ? back : away]
    }
    return state.inForeground ? [away, back] : [back, away]
}

/// Waits `duration` on `clock`, or until the app goes to the background: whether it went.
private func backgroundedBefore(_ duration: Duration, foreground: AppForeground, clock: WaitingRoomClock) async throws -> Bool {
    try await withThrowingTaskGroup(of: Bool.self) { group in
        group.addTask {
            try await clock.sleep(duration)
            return false
        }
        group.addTask {
            try await foreground.wait(until: false)
            return true
        }
        let backgrounded = try await group.next() ?? false
        group.cancelAll()
        return backgrounded
    }
}
