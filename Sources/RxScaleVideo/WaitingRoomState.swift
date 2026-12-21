import Foundation

/// After this long in the background the waiting room has stopped offering the entry to doctors,
/// and the position the screen showed is no longer the patient's: the screen checks again before it
/// shows one. The status reads keep the entry offered; this long without one, it is not.
let backgroundGrace: Duration = .seconds(120)

/// What the waiting-room screen shows. The raw value names the state in its accessibility
/// identifier, `rx_waiting_state_<raw value>`.
enum WaitingPhase: String, CaseIterable, Hashable {
    /// No status yet, or the last one is too old to show.
    case checking
    case waiting
    /// A doctor took the patient; the video call is being loaded.
    case connecting
    case connectFailed = "connect_failed"
    /// The video call's own screen.
    case call
    case timedOut = "timed_out"
    case cancelled
    case left
    /// The entry cannot be read: unknown, or its queue uid is wrong.
    case unavailable

    /// Whether the screen reads the status in this phase.
    var polls: Bool {
        self == .checking || self == .waiting
    }

    /// Whether the entry has left the queue; the screen offers to join it again.
    var ended: Bool {
        self == .timedOut || self == .cancelled || self == .left || self == .unavailable
    }
}

/// Why the video call could not be loaded; each has its own words on the screen.
enum ConnectFailure: Hashable {
    /// The network failed or the server did not answer in time.
    case network
    /// The video link had already expired when it arrived (the device's clock is off).
    case expired
    /// Any other answer the call cannot be loaded from.
    case other
}

/// A place in the queue, as the last status gave it.
struct WaitingPlace: Equatable {
    var position: Int
    var estimatedWaitMinutes: Int
    var doctorsOnline: Int
}

/// The waiting-room screen's state. Times are on the waiting room's clock, which goes on while the
/// device sleeps.
struct WaitingRoomState: Equatable {
    var phase: WaitingPhase = .checking
    /// The last place while `phase` is `.waiting`.
    var place: WaitingPlace?
    /// The app went to the background while the patient waited: the screen warns.
    var leftApp = false
    /// When the app went to the background; `nil` while it is in the foreground.
    var awaySince: Duration?
    /// The last status read failed; the next one follows.
    var reconnecting = false
    /// The patient tapped "Leave the queue" and the request is under way.
    var leaving = false
    /// The last attempt to leave failed.
    var leaveFailed = false
    /// Why the call could not be loaded, in `.connectFailed`.
    var connectFailure: ConnectFailure?
    /// `RxWaitingRoomEvent.allocated` was reported for this entry.
    var allocationReported = false
    /// The next status read waits for the polling interval: the screen came back to checking from a
    /// call that could not be loaded, and an immediate read could loop.
    var readLater = false

    /// The app went to the background at `now`.
    func backgrounded(at now: Duration) -> WaitingRoomState {
        var next = self
        next.awaySince = now
        next.leftApp = leftApp || phase.polls
        return next
    }

    /// The app came back at `now`. After more than `backgroundGrace` away the position is stale: the
    /// screen checks before it shows one again, and never shows the old one.
    func foregrounded(at now: Duration) -> WaitingRoomState {
        guard let since = awaySince else {
            return self
        }
        var next = self
        next.awaySince = nil
        if phase == .waiting && now - since > backgroundGrace {
            next.phase = .checking
            next.place = nil
            next.reconnecting = false
        }
        return next
    }

    /// The screen is shown again after `hidden` off the screen (the app showed another screen over
    /// it), while the app stayed in the foreground. After more than `backgroundGrace` nothing was
    /// read for so long that the position is stale: the screen checks before it shows one again.
    /// The patient did not leave the app, so there is no warning.
    func shownAgain(after hidden: Duration) -> WaitingRoomState {
        guard phase == .waiting && hidden > backgroundGrace else {
            return self
        }
        var next = self
        next.phase = .checking
        next.place = nil
        next.reconnecting = false
        return next
    }

    /// A status arrived. While the patient's own leave is under way only a position counts: the
    /// leave decides what follows (its success ends the entry, whatever the server said meanwhile;
    /// after its failure the next status does).
    func received(_ status: WaitingRoomStatus) -> WaitingRoomState {
        guard phase.polls else {
            return self
        }
        var next = self
        switch status {
        case let .waiting(position, estimatedWaitMinutes, doctorsOnline):
            next.phase = .waiting
            next.place = WaitingPlace(position: position, estimatedWaitMinutes: estimatedWaitMinutes, doctorsOnline: doctorsOnline)
            next.reconnecting = false
            next.readLater = false
            return next
        case .allocated where !leaving:
            next.phase = .connecting
            next.place = nil
            next.reconnecting = false
            next.readLater = false
            next.allocationReported = true
            return next
        case .timedOut where !leaving:
            return ended(.timedOut)
        case .cancelled where !leaving:
            return ended(.cancelled)
        case .allocated, .timedOut, .cancelled:
            return self
        }
    }

    /// A status read failed and the next one follows.
    func readFailed() -> WaitingRoomState {
        guard phase.polls else {
            return self
        }
        var next = self
        next.reconnecting = true
        next.readLater = false
        return next
    }

    /// The polling stopped by itself, without an answer that ends the entry (the HTTP stack
    /// reported a cancellation nobody asked for): it starts again after the polling interval, as
    /// after a failed read.
    func readInterrupted() -> WaitingRoomState {
        guard phase.polls else {
            return self
        }
        var next = readFailed()
        next.readLater = true
        return next
    }

    /// The entry cannot be read any more: while it is polled, or while its call is loaded.
    func unavailable() -> WaitingRoomState {
        phase.polls || phase == .connecting ? ended(.unavailable) : self
    }

    func leaveStarted() -> WaitingRoomState {
        var next = self
        next.leaving = true
        next.leaveFailed = false
        return next
    }

    func leaveSucceeded() -> WaitingRoomState {
        if phase.polls {
            return ended(.left)
        }
        var next = self
        next.leaving = false
        return next
    }

    func leaveFailedNow() -> WaitingRoomState {
        var next = self
        next.leaving = false
        next.leaveFailed = true
        return next
    }

    func connected() -> WaitingRoomState {
        var next = self
        next.phase = .call
        return next
    }

    func connectFailed(_ reason: ConnectFailure) -> WaitingRoomState {
        var next = self
        next.phase = .connectFailed
        next.connectFailure = reason
        return next
    }

    /// The call's link was refused because the entry is not allocated (any more): back to checking,
    /// where the next status read, after the polling interval, decides what follows.
    func recheck() -> WaitingRoomState {
        var next = self
        next.phase = .checking
        next.place = nil
        next.connectFailure = nil
        next.reconnecting = false
        next.readLater = true
        return next
    }

    /// Loads the call (again): after a failure, or when its link expired on the pre-join screen.
    func retryConnect() -> WaitingRoomState {
        var next = self
        next.phase = .connecting
        next.connectFailure = nil
        return next
    }

    /// The entry ended in `phase`: only the warning, the time away and whether Allocated was
    /// reported stay.
    private func ended(_ phase: WaitingPhase) -> WaitingRoomState {
        var next = WaitingRoomState()
        next.phase = phase
        next.leftApp = leftApp
        next.awaySince = awaySince
        next.allocationReported = allocationReported
        return next
    }
}
