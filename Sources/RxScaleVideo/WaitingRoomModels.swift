import Foundation

/// The patient's place in the waiting room: from `WaitingRoomClient.register(…)`, or made from the
/// queue uid your backend got when it registered the patient through the Management API.
///
/// Its `description`, `debugDescription` and mirror leave out `queueUid` and `visitReason`.
/// Equality still compares both.
public struct WaitingRoomEntry: Hashable, Sendable {
    /// The entry's uid. It is also the patient's credential for the entry: whoever has it can read
    /// the entry's status, leave the queue and add a phone number. Keep it in memory, do not log it.
    public var queueUid: String

    /// The reason for the visit, as given at registration; the waiting-room screen shows it. `nil`
    /// when there is none, or when you made the entry from a queue uid.
    public var visitReason: String?

    public init(queueUid: String, visitReason: String? = nil) {
        self.queueUid = queueUid
        self.visitReason = visitReason
    }
}

/// Where a `WaitingRoomEntry` stands.
public enum WaitingRoomStatus: Hashable, Sendable {
    /// In the queue. `position` 1 is next; `estimatedWaitMinutes` is the server's estimate, 0 when
    /// the patient is next; `doctorsOnline` is how many doctors are online for the shop now.
    case waiting(position: Int, estimatedWaitMinutes: Int, doctorsOnline: Int)

    /// A doctor took the patient: `WaitingRoomClient.joinPayload(_:)` gives the video call.
    case allocated

    /// The server ended the entry, because the app stopped reading its status.
    case timedOut

    /// The entry was left (`WaitingRoomClient.leave(_:)`) or cancelled by the practice.
    case cancelled
}

extension WaitingRoomStatus {
    /// Whether no later status follows: the entry has left the queue.
    var isFinal: Bool {
        if case .waiting = self {
            return false
        }
        return true
    }
}

/// The phone number of the patient behind an entry.
///
/// Its `description`, `debugDescription` and mirror leave out `maskedNumber`.
public struct WaitingRoomPhone: Hashable, Sendable {
    /// Whether a number is on file.
    public var hasPhone: Bool

    /// The number on file with all but its last four digits hidden, e.g. `***0100`; `nil` without a
    /// number.
    public var maskedNumber: String?

    public init(hasPhone: Bool, maskedNumber: String?) {
        self.hasPhone = hasPhone
        self.maskedNumber = maskedNumber
    }
}

/// A doctor who is online for a shop's waiting room.
public struct OnlineDoctor: Hashable, Sendable {
    public var uid: String

    /// The doctor's name as the patient sees it, when the doctor has one.
    public var displayName: String?

    public init(uid: String, displayName: String?) {
        self.uid = uid
        self.displayName = displayName
    }
}

extension WaitingRoomEntry: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "WaitingRoomEntry(queueUid: <redacted>, visitReason: \(redacted(visitReason)))"
    }

    public var debugDescription: String {
        description
    }

    public var customMirror: Mirror {
        Mirror(
            self,
            children: ["queueUid": "<redacted>", "visitReason": redactedValue(visitReason)],
            displayStyle: .struct
        )
    }
}

extension WaitingRoomPhone: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "WaitingRoomPhone(hasPhone: \(hasPhone), maskedNumber: \(redacted(maskedNumber)))"
    }

    public var debugDescription: String {
        description
    }

    public var customMirror: Mirror {
        Mirror(
            self,
            children: ["hasPhone": hasPhone, "maskedNumber": redactedValue(maskedNumber)],
            displayStyle: .struct
        )
    }
}

/// `<redacted>` for a value about the patient, `nil` when there is none.
private func redacted(_ text: String?) -> String {
    text == nil ? "nil" : "<redacted>"
}

/// The mirror child of a value about the patient: `"<redacted>"`, or `nil` when there is none.
private func redactedValue(_ text: String?) -> Any {
    if text == nil {
        return Optional<String>.none as Any
    }
    return "<redacted>"
}
